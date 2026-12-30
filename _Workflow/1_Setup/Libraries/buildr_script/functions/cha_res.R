## CREATE 2026-12-24: channel slope from the unconditioned DEM.
## dem_fill_brch.tif (filled/breached, flats given a ~1e-6 gradient) can flatten whole channels:
## zonal max - min was 0.00 m on channels that fall 4-6 m in dem.tif (slope ~1e-6).
## Estimator (whole channel length): the DEM is first reduced to the local minimum in a 3x3 window (the channel bed
## instead of the bank next to a 5 m cell centre), sampled every cell along the channel line, and the slope is the mean of
##   (a) the absolute slope of the linear regression of elevation on distance along the line, and
##   (b) (mean of the first `frac` - mean of the last `frac` of the values) / distance between the two segment centres.
## Both use the whole length, so a single weir, culvert or noisy cell does not decide the result.
## Returns NA for channels shorter than ~25 m (fewer than 7 samples); the caller then keeps the zonal estimate.
#' @param cha sf object with the channel lines
#' @param dem terra SpatRaster (unfilled DEM)
#' @param frac fraction of the channel length used at each end in estimator (b)
#' @param min_slope lower bound of the slope (SWAT+ needs > 0)
#' @param win odd window size (cells) of the local-minimum filter; 1 switches the filter off
channel_dem_slope <- function(cha, dem, frac = 0.2, min_slope = 1e-4, win = 3) {
  step <- mean(terra::res(dem))
  if (win > 1) dem <- terra::focal(dem, w = win, fun = 'min', na.rm = TRUE)
  geom <- sf::st_geometry(cha)
  sl <- vapply(seq_along(geom), function(i) {
    ln  <- sf::st_sfc(geom[[i]], crs = sf::st_crs(cha))
    len <- as.numeric(sf::st_length(ln))
    n   <- ceiling(len / step) + 1
    if (n < 7) return(NA_real_)
    pts <- sf::st_cast(sf::st_line_sample(ln, n = n, type = 'regular'), 'POINT')
    xy  <- sf::st_coordinates(pts)[, 1:2, drop = FALSE]
    ex  <- terra::extract(dem, xy)
    z   <- as.numeric(ex[[ncol(ex)]])     # value column (extract() may also return an ID column)
    d   <- seq(0, len, length.out = n)
    ok  <- is.finite(z)
    z   <- z[ok]; d <- d[ok]
    m   <- length(z)
    if (m < 7) return(NA_real_)
    a   <- abs(unname(stats::coef(stats::lm(z ~ d))[2]))
    k   <- max(3, floor(frac * m))
    if (2 * k >= m) return(max(a, min_slope))
    b   <- abs(mean(z[seq_len(k)]) - mean(z[(m - k + 1):m])) / (mean(d[(m - k + 1):m]) - mean(d[seq_len(k)]))
    max(mean(c(a, b)), min_slope)
  }, numeric(1))
  sl
}

## Calculate terrain properties such as elevation, slope, catchment area,
## channel width/depth for channel and reservoir objects
## Retruns a list with the tibbles 'cha' and 'res' that provide the 
## respective terrain properties for the two spatial object types.
## 
#' @param data_path Path of the project data folder
#'
prepare_terrain_water <- function(data_path) {
  dem  <- rast(paste0(data_path, '/raster/dem_fill_brch.tif'))
  
  dem_res <- mean(res(dem))
  
  vct_files <- list.files(paste0(data_path, '/vector'))
  
  if('res.shp' %in% vct_files) {
    res  <- read_sf(paste0(data_path, '/vector/res.shp')) %>% 
      mutate(area = st_area(.) %>% as.numeric(.) / 1e4)
    res_elev <- zonal(dem, vect(res), 'mean') 
    
    res_terrain <- res %>% 
      st_drop_geometry(.) %>% 
      select(id, area) %>%  
      mutate(elev = res_elev[[1]], .before = area)
    
    db_path <- paste0(data_path, '/tables.sqlite')
    db <- dbConnect(SQLite(), db_path)
    dbWriteTable(db, 'res.terrain', res_terrain, overwrite = TRUE)
    dbDisconnect(db)
  }
  
  if('cha.shp' %in% vct_files) {
    cha  <- read_sf(paste0(data_path, '/vector/cha.shp')) 
    cha_poly <- st_buffer(cha, 0.1*dem_res)
    
    elev_max   <- zonal(dem,  vect(cha_poly), 'max')
    elev_min   <- zonal(dem,  vect(cha_poly), 'min')
    ## CREATE 2026-12-24: slope from the unfilled DEM, used only for channels whose zonal max-min slope on dem_fill_brch.tif is below
    ## cha_slope_dem_below (default 1e-4, i.e. flattened by fill/breach); the other channels keep the original value.
    ## cha_slope_dem = 'none' switches it off; cha_slope_dem_below = Inf uses the DEM slope for all channels.
    slope_dem <- rep(NA_real_, nrow(cha))
    cha_slope_dem <- get0('cha_slope_dem', ifnotfound = 'dem.tif')
    if (!identical(cha_slope_dem, 'none') && file.exists(paste0(data_path, '/raster/', cha_slope_dem))) {
      slope_dem <- channel_dem_slope(cha, rast(paste0(data_path, '/raster/', cha_slope_dem)),
                                     frac = get0('cha_slope_frac', ifnotfound = 0.2),
                                     min_slope = get0('cha_min_slope', ifnotfound = 1e-4))
    }
    ## CREATE 2026-12-14: drainage area accumulated along the object connections.
    ## The DEM based estimate (calculate_contributing_area: cells, quantiles of
    ## iso-basin accumulation) was wrong by a factor of 25 to >400.
    contr_area <- network_contributing_area(data_path, cha$id)

    ## calc_wd() needs m2
    ## width and depth equations: coefficients from settings.R (lup_cha_wd_a, ...);
    ## without them the original USA equations of calc_wd() are used
    awdr <- calc_wd(contr_area$area_m2,
                    a_wd = get0('lup_cha_wd_a', ifnotfound = 2.70),
                    b_wd = get0('lup_cha_wd_b', ifnotfound = 0.352),
                    a_dp = get0('lup_cha_dp_a', ifnotfound = 0.30),
                    b_dp = get0('lup_cha_dp_b', ifnotfound = 0.213),
                    wd_mult = get0('lup_cha_wd_mult', ifnotfound = 1),
                    dp_mult = get0('lup_cha_dp_mult', ifnotfound = 1),
                    min_area_km2 = get0('lup_cha_geom_amin_km2', ifnotfound = 0)) %>% 
      add_column(id = contr_area$id)
    
    cha_terrain <- cha %>% 
      select(id, type) %>% 
      left_join(., awdr, by = 'id') %>%
      mutate(elev_max = elev_max[[1]],
             elev_min = elev_min[[1]],
             elev = (elev_max + elev_min) /2,
             length = st_length(.) %>% as.numeric(.),
             slope  = ((elev_max - elev_min) / length),
             slope  = ifelse(!is.na(slope_dem) & slope < get0('cha_slope_dem_below', ifnotfound = 1e-4), slope_dem, slope),
             length = length / 1e3) %>% # conversion to km
      st_drop_geometry()
    
    db_path <- paste0(data_path, '/tables.sqlite')
    db <- dbConnect(SQLite(), db_path)
    dbWriteTable(db, 'cha.terrain', cha_terrain, overwrite = TRUE)
    dbDisconnect(db)
  }
}

## Build SWAT+ channel input files.
## The function writes the following tables into the intermediate data base
## - cha.chandeg_con
## - cha.hyd_sed_lte_cha 
## - cha.channel_lte_cha
## 
#' @param data_path Path of the project data folder
#'
build_cha_input <- function(data_path) {
  
  vct_files <- list.files(paste0(data_path, '/vector'))
  
  if('cha.shp' %in% vct_files) {
    cha  <- read_sf(paste0(data_path, '/vector/cha.shp'))
    
    db_path <- paste0(data_path, '/tables.sqlite')
    db <- dbConnect(SQLite(), db_path)
    cha_terrain <- dbReadTable(db, 'cha.terrain')
    dbDisconnect(db)
    
    chandeg_con <- cha %>%
      select( - id_sel, -type) %>%
      mutate(area = cha_terrain$contr_area) %>% 
      add_latlon(.) %>% 
      st_drop_geometry() %>%
      mutate(elev = cha_terrain$elev,
             wst_id = NA_integer_,
             cst_id = NA_integer_,
             ovfl   = 0L,
             rule   = 0L,
             lcha_id = id)
    
    hyd_sed_lte_cha <- tibble(
      id        = cha$id,
      name      = create_names(id, 'hydcha'),
      order     = '',
      wd        = cha_terrain$width,
      dp        = cha_terrain$depth,
      slp       = cha_terrain$slope,
      len       = cha_terrain$length,
      ## The column names are those of the SWAT+ Editor database. SWAT+ rev 62
      ## reads by position: erod_fact = bank_exp (unused), cov_fact = cov,
      ## wd_rto = sinu, eq_slp = vcr_coef, bed_load = bankfull_flo.
      mann      = get0('lup_cha_mann', ifnotfound = 0.05),
      k         = 1.0,
      erod_fact = 0.01,
      cov_fact  = get0('lup_cha_cov', ifnotfound = 0.005),
      wd_rto    = channel_sinuosity(cha),
      eq_slp    = get0('lup_cha_vcr_coef', ifnotfound = 1),
      d50       = 12.0,
      clay      = 50.0,
      carbon    = 0.04,
      dry_bd    = 1.0,
      side_slp  = 0.5,
      bed_load  = get0('lup_cha_bankfull_flo', ifnotfound = 1),
      ## fps and fpn are set here: swat62_migrate_channels() replaces them only
      ## if all of fps, fpn, n_conc, p_conc and p_bio are still equal to 1
      fps       = 0.00001,
      fpn       = 0.1,
      n_conc    = get0('lup_cha_n_conc', ifnotfound = 0),
      p_conc    = get0('lup_cha_p_conc', ifnotfound = 0),
      p_bio     = get0('lup_cha_p_bio', ifnotfound = 0),
      description = '')
    
    channel_lte_cha <- tibble(
      id          = cha$id,
      name        = cha$name,
      init_id     = 1L,
      hyd_id      = hyd_sed_lte_cha$id,
      sed_id      = NA_integer_,
      nut_id      = 1L,
      description = ''
    )
    
    db_path <- paste0(data_path, '/tables.sqlite')
    db <- dbConnect(SQLite(), db_path)
    dbWriteTable(db, 'cha.chandeg_con', chandeg_con, overwrite = TRUE)
    dbWriteTable(db, 'cha.hyd_sed_lte_cha', hyd_sed_lte_cha, overwrite = TRUE)
    dbWriteTable(db, 'cha.channel_lte_cha', channel_lte_cha, overwrite = TRUE)
    dbDisconnect(db)
    
  }
}

## Build SWAT+ reservoir input files.
## The function writes the following tables into the intermediate data base:
## - res.reservoir_con
## - res.hydrology_res
## - res.reservoir_res
## 
#' @param data_path Path to the project data folder
#' 
build_res_input <- function(data_path) {
  
  vct_files <- list.files(paste0(data_path, '/vector'))
  
  if('res.shp' %in% vct_files) {
    res  <- read_sf(paste0(data_path, '/vector/res.shp'))
    
    db_path <- paste0(data_path, '/tables.sqlite')
    db <- dbConnect(SQLite(), db_path)
    res_terrain <- dbReadTable(db, 'res.terrain')
    dbDisconnect(db)
    
    reservoir_con<- res %>%
      select(-id_sel) %>%
      mutate(area = res_terrain$area) %>% 
      add_latlon(.) %>% 
      st_drop_geometry() %>%
      mutate(elev = res_terrain$elev,
             wst_id = NA_integer_,
             cst_id = NA_integer_,
             ovfl   = 0L,
             rule   = 0L,
             res_id = id)
    
    hydrology_res <- tibble(
      id      = reservoir_con$id,
      name    = reservoir_con$name,
      yr_op   = 1L,
      mon_op  = 1L,
      area_ps = reservoir_con$area,
      vol_ps  = area_ps * 10,
      area_es = area_ps * 1.15,
      vol_es  = area_es* 10,
      k       = 0.0,
      evap_co = 0.6,
      shp_co1 = 0.0,
      shp_co2 = 0.0)
    
    reservoir_res <- tibble(
      id          = reservoir_con$id,
      name        = reservoir_con$name,
      init_id     = 1L,
      hyd_id      = hydrology_res$id,
      rel_id      = 39L, # default release type?
      sed_id      = 1L,
      nut_id      = 1L,
      description = '')
    
    db_path <- paste0(data_path, '/tables.sqlite')
    db <- dbConnect(SQLite(), db_path)
    dbWriteTable(db, 'res.reservoir_con', reservoir_con, overwrite = TRUE)
    dbWriteTable(db, 'res.hydrology_res', hydrology_res, overwrite = TRUE)
    dbWriteTable(db, 'res.reservoir_res', reservoir_res, overwrite = TRUE)
    dbDisconnect(db)
  }
}

## Sinuosity of each channel: length / straight distance between its two ends,
## not lower than 'min_sinu' (the lower limit applied by SWAT+ rev 62).
## 
#' @param cha Channel layer (sf)
#' @param min_sinu Lower limit, also used where the two ends coincide
#'
channel_sinuosity <- function(cha, min_sinu = 1.05) {
  geom <- st_geometry(cha)
  sinu <- vapply(seq_along(geom), function(i) {
    g <- geom[i]
    if (st_geometry_type(g) == 'MULTILINESTRING') g <- st_line_merge(g)
    xy <- st_coordinates(g)[, c('X', 'Y')]
    straight <- sqrt(sum((xy[1, ] - xy[nrow(xy), ])^2))
    as.numeric(st_length(g)) / straight
  }, numeric(1))
  sinu[!is.finite(sinu)] <- min_sinu
  pmax(sinu, min_sinu)
}

## SWATbuildR links reservoirs that touch each other in both directions. Step 5b
## of setup_workflow.R (fix_reciprocal_reservoir_links() in model_fixes/
## reservoirs.R) removes one of the two links from the project database, but only
## after the channel geometry was calculated. The same rule is applied here to
## the table in memory: the link from the higher to the lower reservoir is kept
## (equal elevation: from the smaller to the larger one, then by id), and the
## remaining fractions of a reservoir are rescaled to 1.
## 
#' @param res_out Table 'res.reservoir_con_out'
#' @param res_ter Table 'res.terrain' (id, elev, area)
#'
drop_reciprocal_res_links <- function(res_out, res_ter) {
  a <- res_out$reservoir_con_id
  b <- res_out$obj_id
  is_res <- res_out$obj_typ %in% 'res'
  twoway <- is_res & paste(a, b) %in% paste(b, a)[is_res]
  if (!any(twoway)) return(res_out)
  i <- match(a, res_ter$id)
  j <- match(b, res_ter$id)
  elev <- res_ter$elev
  size <- res_ter$area
  keep <- elev[i] > elev[j] | (elev[i] == elev[j] &
    (size[i] < size[j] | (size[i] == size[j] & a < b)))
  if (anyNA(keep[twoway])) stop('Missing elevation or area for a reciprocal reservoir link.')
  res_out <- res_out[!twoway | keep, ]
  res_out$frac <- res_out$frac / ave(res_out$frac, res_out$reservoir_con_id, FUN = sum)
  res_out
}

## Drainage area (m2) of each channel: areas of all land objects and reservoirs
## upstream, accumulated along the connections already in tables.sqlite
## ('rtu.connect_ids' = land connections with loops resolved, and the channel
## and reservoir outflow tables). Land that does not reach the network (closed
## depressions, reservoirs without outflow) is not counted. Connections added
## after the model build (e.g. reservoir spill) are not included.
## 
#' @param data_path Path of the project data folder
#' @param cha_id Channel ids
#' @param min_area Lower limit in m2 (headwater channels)
#'
network_contributing_area <- function(data_path, cha_id, min_area = 1e5) {
  hru <- read_sf(paste0(data_path, '/vector/hru.shp'))
  db <- dbConnect(SQLite(), paste0(data_path, '/tables.sqlite'))
  tbl <- function(x) if (dbExistsTable(db, x)) dbReadTable(db, x) else NULL
  land    <- tbl('rtu.connect_ids')
  cha_out <- tbl('cha.chandeg_con_out')
  res_out <- tbl('res.reservoir_con_out')
  res_ter <- tbl('res.terrain')   # area in ha
  dbDisconnect(db)
  stopifnot(!is.null(land), !is.null(cha_out))
  if (!is.null(res_out)) res_out <- drop_reciprocal_res_links(res_out, res_ter)
  
  ## land connections: id_to > 0 land, -id channel, -(10000 + id) reservoir
  to <- ifelse(land$id_to > 0, paste0('lnd', land$id_to),
               ifelse(land$id_to < -1e4, paste0('res', -land$id_to - 1e4),
                      paste0('sdc', -land$id_to)))
  edge <- rbind(
    data.frame(from = paste0('lnd', land$id_from), to = to, frc = land$flow_frc),
    data.frame(from = paste0('sdc', cha_out$chandeg_con_id),
               to = paste0(cha_out$obj_typ, cha_out$obj_id), frc = cha_out$frac),
    if (!is.null(res_out)) data.frame(from = paste0('res', res_out$reservoir_con_id),
               to = paste0(res_out$obj_typ, res_out$obj_id), frc = res_out$frac))
  
  own <- data.frame(node = paste0('lnd', hru$id), area = as.numeric(st_area(hru)))
  if (!is.null(res_ter)) {
    own <- rbind(own, data.frame(node = paste0('res', res_ter$id), area = res_ter$area * 1e4))
  }
  
  node <- unique(c(own$node, edge$from, edge$to))
  from <- match(edge$from, node)
  to   <- match(edge$to, node)
  acc  <- numeric(length(node))
  acc[match(own$node, node)] <- own$area
  n_in <- tabulate(to, length(node))
  
  ## topological accumulation, one level of the network at a time
  ready <- which(n_in == 0)
  done  <- logical(length(node))
  while (length(ready) > 0) {
    done[ready] <- TRUE
    k <- which(from %in% ready)
    if (length(k) == 0) break
    add <- rowsum(acc[from[k]] * edge$frc[k], to[k])
    i <- as.integer(rownames(add))
    acc[i] <- acc[i] + add[, 1]
    n_in <- n_in - tabulate(to[k], length(node))
    ready <- i[n_in[i] == 0 & !done[i]]
  }
  ## every node with incoming flow must have received all of it
  if (any(n_in > 0)) {
    stop('network_contributing_area(): loops in the object connections (', sum(n_in > 0), ' objects).')
  }
  
  area <- acc[match(paste0('sdc', cha_id), node)]
  area[is.na(area)] <- 0
  tibble(id = cha_id, area_m2 = pmax(area, min_area))
}
