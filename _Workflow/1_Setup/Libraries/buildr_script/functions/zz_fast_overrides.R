# Optional raster-wide calculations for large setups and worker limits for loop checks.

buildr_cores_to_use <- function(n_jobs, min_jobs = 200) {
  n <- get0('buildr_n_cores', envir = globalenv(), ifnotfound = 1)
  n_avail <- parallel::detectCores(logical = TRUE)
  if (is.na(n_avail)) n_avail <- 2
  n <- max(1, min(as.integer(n), n_avail - 1))
  if (n_jobs < min_jobs) n <- 1
  n
}

calculate_land_connectivity_fast <- function(data_path) {
  fpnt <- rast(paste0(data_path, '/raster/fpnt_dem_watr_burn.tif'))
  flac <- rast(paste0(data_path, '/raster/flac_dem_watr_burn.tif'))

  hru <- read_sf(paste(paste0(data_path, '/vector/hru.shp')))
  if (!'cha_id' %in% names(hru)) {
    hru$cha_id <- NA_integer_
    hru$flow <- NA_character_
  }
  id_rst <- rasterize(vect(hru), fpnt, 'id')

  vct_files <- list.files(paste0(data_path, '/vector'))

  if('cha.shp' %in% vct_files) {
    cha_rst <- rast(paste0(data_path, '/raster/cha_id_buffer_rst.tif'))
    id_rst  <- cover(cha_rst, id_rst)
  }

  if('res.shp' %in% vct_files) {
    res_rst <- rast(paste0(data_path, '/raster/res_id_rst.tif'))
    res_rst <- -1e4 - res_rst
    id_rst  <- cover(id_rst, res_rst)
  }

  id_iter <- hru$id

  cat('Calculating land object connectivity (vectorised):\n')
  t0 <- now()

  id_v  <- values(id_rst, mat = FALSE)
  pnt_v <- values(fpnt,   mat = FALSE)
  acc_v <- values(flac,   mat = FALSE)
  n_r <- nrow(fpnt)
  n_c <- ncol(fpnt)

  ## Objects routed by the raster analysis (same rule as the original loop)
  ids_rst <- hru$id[hru$flow %in% c(NA, 'til')]

  ## All cells of these objects that have a D8 flow direction
  cell <- which(id_v %in% ids_rst & !is.na(pnt_v))
  ## Whitebox D8 codes: 1 NE, 2 E, 4 SE, 8 S, 16 SW, 32 W, 64 NW, 128 N
  k   <- match(pnt_v[cell], c(1, 2, 4, 8, 16, 32, 64, 128))
  row <- (cell - 1) %/% n_c + 1 + c(-1, 0, 1, 1, 1, 0, -1, -1)[k]
  col <- (cell - 1) %%  n_c + 1 + c( 1, 1, 1, 0,-1,-1, -1,  0)[k]
  ok  <- !is.na(k) & row >= 1 & row <= n_r & col >= 1 & col <= n_c

  id_from  <- id_v[cell[ok]]
  id_to    <- id_v[(row[ok] - 1) * n_c + col[ok]]
  flow_acc <- acc_v[cell[ok]]
  keep <- !is.na(id_to) & id_to != id_from

  ## Same message as the original loop for objects without any raster cell
  id_small <- ids_rst[!ids_rst %in% id_v]
  for (i in id_small) {
    cat('\nObject with id: ', i, 'too small! Skipped in land connectivity calculation. \n')
  }
  rm(id_v, pnt_v, acc_v, cell, k, row, col, ok)

  connect_rst <- tibble(id_from  = id_from[keep],
                        id_to    = id_to[keep],
                        flow_acc = flow_acc[keep]) %>%
    group_by(id_from, id_to) %>%
    summarise(flow_acc = sum(flow_acc), .groups = 'drop')

  ## Objects that drain completely into a defined channel ('tot')
  hru_tot <- hru %>%
    st_drop_geometry(.) %>%
    filter(., !(flow %in% c(NA, 'til')) & !is.na(cha_id) & flow == 'tot')
  connect_tot <- tibble(id_from  = hru_tot$id,
                        id_to    = - hru_tot$cha_id,
                        flow_acc = rep(1, nrow(hru_tot)))

  connect_ids <- bind_rows(connect_rst, connect_tot) %>%
    arrange(id_from, id_to)

  finish_progress(length(id_iter), t0, 'Land objects')

  cat('\nCleaning up land object connectivities...\n')

  ## FAST: same rule as the original row-by-row while loop, applied at once.
  connect_ids <- net_reverse_connections(connect_ids)

  cat(green('  \U2714 '), 'Done!')
  cat('\n\n')
  cat("Analyzing land objects for 'sink units':\n")
  id_no_conn <- id_iter[!id_iter %in% unique(connect_ids$id_from)]
  n_no_conn  <- length(id_no_conn)

  if(n_no_conn > 0) {
    cat(red('  \U2718 '), n_no_conn, print_plural('land object', n_no_conn), 'with no connections identified. \n\n',
        " The identified units are sinks and do not further route receiving water!\n",
        " The connections of these units have to be resolved manually.\n",
        ' You can resolve this issue in the following ways: \n\n',
        " - Edit the land input layer and adjust the boundaries of these units to better \n",
        "   fit the flow accumulation and the flow pointer.\n\n",
        " - Add additional connections manually (routine for that will be implemented soon).\n\n",
        " - Leave units unconnected. Some land objects may be actual sinks in the landscape.\n\n",
        " Use the layer 'land_no_connection.gpkg' that was written to \n",
        ' ', paste0(data_path, '/vector'),'\n',
        " together with the layers 'flac_dem_watr_burn.tif', 'fpnt_dem_watr_burn.tif' \n",
        " and the DEM 'dem_watr_burn.tif' which were saved in\n",
        ' ', paste0(data_path, '/raster'), '\n',
        ' to analyze the sink land objects.')

    hru_no_conn <- filter(hru, id %in% id_no_conn)
    write_sf(hru_no_conn,
             dsn = paste0(data_path, '/vector/land_no_connection.gpkg'),
             layer = 'no_connection')

  } else {
    cat(green('  \U2714 '), 'No sink land objects identified.\n')
  }

  db_path <- paste0(data_path, '/tables.sqlite')
  db <- dbConnect(SQLite(), db_path)
  dbWriteTable(db, 'connect_ids', connect_ids, overwrite = TRUE)
  dbDisconnect(db)
}

check_raster_coverage_fast <- function(rst, vct_layer, data_path, label, cov_frc) {
  layer <- read_sf(paste0(data_path, '/vector/', vct_layer, '.shp'))
  v <- vect(layer)
  if (!same.crs(v, rst)) v <- project(v, crs(rst))
  ## units outside the raster must count as not covered: extend the grid with NA
  ev <- ext(v); er <- ext(rst)
  if (ev$xmin < er$xmin || ev$xmax > er$xmax || ev$ymin < er$ymin || ev$ymax > er$ymax)
    rst <- extend(rst, ext(min(er$xmin, ev$xmin), max(er$xmax, ev$xmax),
                           min(er$ymin, ev$ymin), max(er$ymax, ev$ymax)), snap = 'out')
  id_rst <- rasterize(v, rst, field = seq_len(nrow(layer)))
  z <- zonal(!is.na(rst), id_rst, fun = 'mean', na.rm = TRUE)
  cov <- rep(NA_real_, nrow(layer))
  cov[z[[1]]] <- z[[2]]
  if (any(is.na(cov)))
    message(sum(is.na(cov)), ' ', vct_layer, ' units contain no ', label,
            ' cell centre (too small for the grid); coverage not checked for them.')
  unit_low_cover <- !is.na(cov) & cov < cov_frc
  if(any(unit_low_cover)) {
    id_msg <- paste(layer$id[unit_low_cover], collapse = ', ')
    stop('\nThe units with the following ids do have a coverage by the ',
         label, ' layer of less than ', cov_frc*100, '%:\n', id_msg,
         '\nPlease update the ', label, ' layer for better coverage before you continue!'
    )
  }
}

aggregate_hru_dem_soil_fast <- function(data_path) {
  dem  <- rast(paste0(data_path, '/raster/dem.tif'))
  slp  <- rast(paste0(data_path, '/raster/slope.tif'))
  soil <- rast(paste0(data_path, '/raster/soil.tif'))

  ## Conversion from percent to m/m (Unit used in SWAT+)
  slp <- slp / 100
  slp[slp > 999] <- NA # Remove non plausible large slope values

  hru  <- read_sf(paste0(data_path, '/vector/hru.shp'))
  hru_rst <- rasterize(vect(hru), dem, 'id')

  zone <- values(hru_rst, mat = FALSE)
  in_hru <- which(!is.na(zone))
  zone <- zone[in_hru]

  mean_by_zone <- function(r) {
    v <- values(r, mat = FALSE)[in_hru]
    ok <- !is.na(v)
    s <- tapply(v[ok], zone[ok], mean)
    unname(s[match(hru$id, as.numeric(names(s)))])
  }
  elev  <- mean_by_zone(dem)
  slope <- mean_by_zone(slp)

  soil_v <- values(soil, mat = FALSE)[in_hru]
  ok <- !is.na(soil_v)
  soil_mode <- tibble(id = zone[ok], soil = soil_v[ok], ord = seq_len(sum(ok))) %>%
    group_by(id, soil) %>%
    summarise(n = n(), first = min(ord), .groups = 'drop') %>%
    arrange(id, desc(n), first) %>%
    distinct(id, .keep_all = TRUE)
  soil_hru <- soil_mode$soil[match(hru$id, soil_mode$id)]

  hru_tbl <- tibble(id    = hru$id,
                    elev  = elev,
                    slope = slope,
                    soil  = soil_hru) %>%
    mutate(slope = ifelse(is.na(slope), 0.005, slope))

  db_path <- paste0(data_path, '/tables.sqlite')
  db <- dbConnect(SQLite(), db_path)
  dbWriteTable(db, 'hru_terrain_soil', hru_tbl, overwrite = TRUE)
  dbDisconnect(db)
}
