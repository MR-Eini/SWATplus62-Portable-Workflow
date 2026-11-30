## =============================================================================
## aquifers.R
##
## Optional aquifer modifications for the SWATbuildR-based setup workflow.
## Used by setup_workflow.R in steps 5d, 9 and 17. Nothing here is catchment
## specific; every function works with a single aquifer (the SWATbuildR
## default) as well as with several zonal aquifers.
##
## Functions
##   set_aquifer_parameters(db_path, params)
##       Step 5d. Overwrite selected aquifer_aqu parameters (e.g. alpha_bf,
##       spec_yld) in the project .sqlite, for all aquifers or for selected ones.
##   build_zonal_aquifers(db_path, zones_path, params = NULL, zone_layer = NULL)
##       Step 5d (optional). Replace the single aquifer by one aquifer per
##       polygon of a zone layer. Recharge of a zone's routing units then
##       returns only to the channels of that zone.
##   link_aquifer_channels_zonal(dir_path, db_path)
##       Step 9. Zonal version of link_aquifer_channels() (aqu_cha.lin with one
##       line per aquifer).
##   route_aquifers_to_channels(txt_path, db_path = NULL)
##       Step 9. Route aquifer outflow to the channels through aquifer.con
##       instead of the geomorphic baseflow option (aqu_cha.lin). Works for
##       one or several aquifers.
##   reservoir_aquifer_ids(db_path, res_ids)
##       Step 17. Aquifer that receives the water of a closed reservoir.
##
## Why aquifer.con instead of aqu_cha.lin (SWAT+ rev 62.0.0, checked in
## src/sd_channel_control3.f90, lines 120-121): with geomorphic baseflow the
## aquifer flow is added to a channel as
##     rto = aqu_inflo / ht1%flo ;  tsin = (1 + rto) * tsin
## When a channel receives no inflow on a given day (ht1%flo = 0) this is a
## division by zero and the channel hydrographs become NaN, which removes water
## from everything downstream. Channels without any upstream inflow (headwater
## channels without routing units, or channels added to the network after the
## land objects were delineated) trigger it. Routing through aquifer.con does
## not use this code and gives the same distribution of baseflow over the
## channels (fractions proportional to channel length).
## =============================================================================

## -----------------------------------------------------------------------------
## Aquifer parameters
## -----------------------------------------------------------------------------

## params: either a named list / named numeric vector (applied to all aquifers),
## e.g. list(alpha_bf = 0.01, spec_yld = 0.1), or a data.frame with a column
## aqu_id plus the parameter columns (applied to the listed aquifers only).
set_aquifer_parameters <- function(db_path, params) {
  if (is.null(params) || length(params) == 0) return(invisible(NULL))
  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(db))
  DBI::dbWithTransaction(db, update_aquifer_parameters(db, params))
}

update_aquifer_parameters <- function(db, params) {
  if (is.null(params) || !length(params)) return(invisible(NULL))
  aqa <- DBI::dbReadTable(db, 'aquifer_aqu')
  if (is.data.frame(params)) {
    if (!'aqu_id' %in% names(params)) stop('params data.frame needs a column aqu_id.')
    ids <- params$aqu_id
    pars <- setdiff(names(params), 'aqu_id')
  } else {
    ids <- aqa$id
    pars <- names(params)
    if (is.null(pars) || any(!nzchar(pars))) stop('params must be named.')
  }
  unknown <- setdiff(pars, setdiff(names(aqa), c('id', 'name')))
  if (length(unknown)) stop('Unknown aquifer_aqu column(s): ', paste(unknown, collapse = ', '))
  if (anyNA(ids) || anyDuplicated(ids) || !all(ids %in% aqa$id)) {
    stop('Aquifer parameter IDs must be unique existing aquifer IDs.')
  }
  expected <- if (is.data.frame(params)) nrow(params) else 1L
  for (p in pars) {
    if (!is.numeric(params[[p]]) || any(!is.finite(params[[p]])) ||
        length(params[[p]]) != expected) {
      stop('Invalid numeric values for aquifer parameter ', p, '.')
    }
    value <- if (is.data.frame(params)) params[[p]] else rep(params[[p]], length(ids))
    DBI::dbExecute(db, sprintf('UPDATE aquifer_aqu SET "%s" = ? WHERE id = ?', p),
                   params = list(as.numeric(value), as.integer(ids)))
  }
  cat('set_aquifer_parameters:', paste(pars, collapse = ', '), 'updated for',
      length(ids), 'aquifer(s)\n')
  invisible(TRUE)
}

## -----------------------------------------------------------------------------
## Zonal aquifers
## -----------------------------------------------------------------------------

## Zone id of points given in WGS84 lon/lat (point in polygon, falling back to
## the nearest polygon).
zone_of_points <- function(lon, lat, zones) {
  pts <- sf::st_transform(sf::st_as_sf(data.frame(lon = lon, lat = lat),
                                       coords = c('lon', 'lat'), crs = 4326),
                          sf::st_crs(zones))
  i <- sapply(sf::st_intersects(pts, zones), function(x) if (length(x)) x[1] else NA_integer_)
  miss <- is.na(i)
  if (any(miss)) i[miss] <- sf::st_nearest_feature(pts[miss, ], zones)
  zones$aqu_id[i]
}

## zones_path: polygon layer with an integer column aqu_id numbered 1..N
##   (optional text column 'name' or 'description' is used in the report).
## Modifies the project .sqlite: aquifer_con, aquifer_aqu, every 'aqu' link in
## rout_unit_con_out and reservoir_con_out, and writes the mapping tables
## zonal_aqu_cha and zonal_aqu_res. Safe to run more than once.
## Channel -> aquifer assignment: the zone whose routing units drain the largest
## area into the channel; channels without direct routing unit inflow and
## reservoirs are assigned by their coordinates.
build_zonal_aquifers <- function(db_path, zones_path, params = NULL,
                                 zone_layer = NULL) {
  zones <- if (is.null(zone_layer)) sf::read_sf(zones_path) else sf::read_sf(zones_path, layer = zone_layer)
  if (!nrow(zones) || !is.numeric(zones$aqu_id) || anyNA(zones$aqu_id) ||
      !identical(sort(as.numeric(zones$aqu_id)), as.numeric(seq_len(nrow(zones))))) {
    stop('Aquifer zones must have unique integer aqu_id values from 1 to the number of zones.')
  }
  zones <- zones[order(zones$aqu_id), ]
  n_aqu <- nrow(zones)

  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(db))
  ru   <- DBI::dbReadTable(db, 'rout_unit_con')
  ruo  <- DBI::dbReadTable(db, 'rout_unit_con_out')
  rsc  <- DBI::dbReadTable(db, 'reservoir_con')
  rso  <- DBI::dbReadTable(db, 'reservoir_con_out')
  chc  <- DBI::dbReadTable(db, 'chandeg_con')
  aqc0 <- DBI::dbReadTable(db, 'aquifer_con')
  aqa0 <- DBI::dbReadTable(db, 'aquifer_aqu')

  ## The template is always the original aquifer 1, so repeated runs stay consistent.
  has_template <- DBI::dbExistsTable(db, 'zonal_aqu_template')
  if (has_template) {
    aqa0 <- DBI::dbReadTable(db, 'zonal_aqu_template')
    aqc0 <- DBI::dbReadTable(db, 'zonal_aqc_template')
  }

  ## 1) zones of routing units and reservoirs
  ru$aqu  <- zone_of_points(ru$lon, ru$lat, zones)
  rsc$aqu <- if (nrow(rsc)) zone_of_points(rsc$lon, rsc$lat, zones) else integer(0)

  ## 2) zones of channels: by the area of routing units that drain into them
  lk <- ruo[ruo$obj_typ == 'sdc' & ruo$hyd_typ %in% c('tot', 'sur'), ]
  lk$area <- ru$area[match(lk$rtu_con_id, ru$id)] * lk$frac
  lk$aqu  <- ru$aqu[match(lk$rtu_con_id, ru$id)]
  chc$aqu <- rep(NA_integer_, nrow(chc))
  lk <- lk[stats::complete.cases(lk[, c('obj_id', 'aqu', 'area')]), ]
  if (nrow(lk)) {
    agg <- stats::aggregate(area ~ obj_id + aqu, data = lk, FUN = sum)
    agg <- agg[order(agg$obj_id, -agg$area), ]
    agg <- agg[!duplicated(agg$obj_id), ]
    chc$aqu <- agg$aqu[match(chc$id, agg$obj_id)]
  }
  miss <- is.na(chc$aqu)
  if (any(miss)) chc$aqu[miss] <- zone_of_points(chc$lon[miss], chc$lat[miss], zones)
  empty <- setdiff(seq_len(n_aqu), chc$aqu)
  if (length(empty)) stop('Aquifers without channels: ', paste(empty, collapse = ', '),
                          ' - merge these zones with their neighbours.')

  ## 3) aquifer_aqu and aquifer_con
  aqa <- aqa0[rep(1, n_aqu), ]
  aqa$id <- seq_len(n_aqu); aqa$name <- paste0('aqu', aqa$id)
  aqc <- aqc0[rep(1, n_aqu), ]
  aqc$id <- seq_len(n_aqu); aqc$name <- aqa$name; aqc$aqu_id <- aqa$id
  for (k in seq_len(n_aqu)) {
    s <- ru$aqu == k
    w <- ru$area[s]
    if (!length(w) || any(!is.finite(w)) || sum(w) <= 0) {
      stop('Aquifer ', k, ' needs routing units with positive area.')
    }
    aqc$area[k] <- sum(w)
    aqc$lat[k]  <- stats::weighted.mean(ru$lat[s], w)
    aqc$lon[k]  <- stats::weighted.mean(ru$lon[s], w)
    aqc$elev[k] <- stats::weighted.mean(ru$elev[s], w)
    if ('wst_id' %in% names(ru) && any(!is.na(ru$wst_id[s]))) {
      tb <- table(ru$wst_id[s]); aqc$wst_id[k] <- as.integer(names(tb)[which.max(tb)])
    }
  }
  ## 4) links to the aquifer (rhg, and tot from step 5c) -> aquifer of the zone
  i <- which(ruo$obj_typ == 'aqu')
  new_id <- ru$aqu[match(ruo$rtu_con_id[i], ru$id)]
  j <- which(rso$obj_typ == 'aqu')
  res_id <- rsc$aqu[match(rso$reservoir_con_id[j], rsc$id)]
  if (anyNA(new_id) || anyNA(res_id)) stop('Aquifer links refer to an unknown routing unit or reservoir.')
  DBI::dbWithTransaction(db, {
    if (!has_template) {
      DBI::dbWriteTable(db, 'zonal_aqu_template', aqa0[1, ])
      DBI::dbWriteTable(db, 'zonal_aqc_template', aqc0[1, ])
    }
    DBI::dbExecute(db, 'DELETE FROM aquifer_con_out')
    DBI::dbExecute(db, 'DELETE FROM aquifer_con')
    DBI::dbExecute(db, 'DELETE FROM aquifer_aqu')
    DBI::dbAppendTable(db, 'aquifer_aqu', aqa)
    DBI::dbAppendTable(db, 'aquifer_con', aqc)
    if (length(i)) {
      DBI::dbExecute(db, 'UPDATE rout_unit_con_out SET obj_id = ? WHERE id = ?',
                     params = list(new_id, ruo$id[i]))
    }
    if (length(j)) {
      DBI::dbExecute(db, 'UPDATE reservoir_con_out SET obj_id = ? WHERE id = ?',
                     params = list(res_id, rso$id[j]))
    }
    DBI::dbWriteTable(db, 'zonal_aqu_cha', data.frame(cha_id = as.integer(chc$id), aqu_id = as.integer(chc$aqu)), overwrite = TRUE)
    DBI::dbWriteTable(db, 'zonal_aqu_res', data.frame(res_id = as.integer(rsc$id), aqu_id = as.integer(rsc$aqu)), overwrite = TRUE)
    update_aquifer_parameters(db, params)
  })

  ## report
  label <- if ('description' %in% names(zones)) zones$description else if ('name' %in% names(zones)) zones$name else rep('', n_aqu)
  rep <- data.frame(aqu_id = zones$aqu_id,
                    description = label,
                    area_ha = round(aqc$area),
                    n_ru  = as.vector(table(factor(ru$aqu, seq_len(n_aqu)))),
                    n_cha = as.vector(table(factor(chc$aqu, seq_len(n_aqu)))),
                    n_res = as.vector(table(factor(rsc$aqu, seq_len(n_aqu)))))
  cat('build_zonal_aquifers:', n_aqu, 'aquifers;', length(i), 'routing unit links and',
      length(j), 'reservoir links redirected\n')
  print(rep, row.names = FALSE)
  utils::write.csv(rep, file.path(dirname(db_path), 'zonal_aquifers_report.csv'), row.names = FALSE)

  invisible(rep)
}

## Zonal aqu_cha.lin: one line per aquifer, channels of that zone only.
link_aquifer_channels_zonal <- function(dir_path, db_path) {
  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  map <- DBI::dbReadTable(db, 'zonal_aqu_cha')
  DBI::dbDisconnect(db)

  ## channel ids actually present in chandeg.con
  cha_txt <- readr::read_lines(file.path(dir_path, 'chandeg.con'), skip = 2, lazy = FALSE)
  cha_ids <- as.numeric(sapply(strsplit(trimws(cha_txt), '[[:space:]]+'), `[`, 1))
  if (!setequal(cha_ids, map$cha_id))
    stop('chandeg.con and zonal_aqu_cha do not match - rerun build_zonal_aquifers() and write.exe.')

  lines <- c('aquifer-channel linkage: geomorphic baseflow (zonal)',
             'aqu_id    aqu_name    elem_tot    elements')
  for (a in sort(unique(map$aqu_id))) {
    el <- build_cha_id_list(sort(map$cha_id[map$aqu_id == a]))
    lines <- c(lines, paste(sprintf('%6d', a), sprintf('%11s', paste0('aqu', a)),
                            sprintf('%8d', length(el)), '   ', paste(el, collapse = '  ')))
  }
  readr::write_lines(lines, file.path(dir_path, 'aqu_cha.lin'))

  file_cio <- readr::read_lines(file.path(dir_path, 'file.cio'), lazy = FALSE)
  file_cio <- SWATreadR::swat_cio_set(file_cio, 'link', 2L, 'aqu_cha.lin')
  readr::write_lines(file_cio, file.path(dir_path, 'file.cio'))
  cat('aqu_cha.lin:', length(unique(map$aqu_id)), 'aquifers,', nrow(map), 'channels\n')
}

## Aquifer for closed reservoirs (step 17); aquifer 1 if there are no zones.
reservoir_aquifer_ids <- function(db_path, res_ids) {
  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(db))
  if (!DBI::dbExistsTable(db, 'zonal_aqu_res')) return(rep(1L, length(res_ids)))
  map <- DBI::dbReadTable(db, 'zonal_aqu_res')
  out <- map$aqu_id[match(res_ids, map$res_id)]
  out[is.na(out)] <- 1L
  as.integer(out)
}

## -----------------------------------------------------------------------------
## route_aquifers_to_channels(txt_path, db_path)
##
## Writes, for each aquifer in aquifer.con, outflow links ('tot') to all channels
## of its zone with fractions proportional to channel length (the distribution
## the geomorphic method uses when all channels carry flow) and switches
## aqu_cha.lin off in file.cio. With zonal aquifers the channels of a zone are
## taken from the table zonal_aqu_cha; otherwise all channels belong to the
## single aquifer. See the header of this file for the reason.
## No loops are possible as long as channels do not route into aquifers.
## Run after write.exe (step 9). Safe to run more than once (the original
## aquifer.con is kept as aquifer.con.bkp_geomorphic and always used as input).
## -----------------------------------------------------------------------------
route_aquifers_to_channels <- function(txt_path, db_path) {
  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  len <- DBI::dbGetQuery(db, paste(
    'SELECT c.id AS cha_id, h.len AS len FROM chandeg_con c',
    'JOIN channel_lte_cha l ON c.lcha_id = l.id',
    'JOIN hyd_sed_lte_cha h ON l.hyd_id = h.id'))
  map <- if (DBI::dbExistsTable(db, 'zonal_aqu_cha')) {
    DBI::dbReadTable(db, 'zonal_aqu_cha')
  } else {
    data.frame(cha_id = as.integer(len$cha_id), aqu_id = 1L)
  }
  DBI::dbDisconnect(db)
  map$len <- len$len[match(map$cha_id, len$cha_id)]
  if (anyNA(map$len)) stop('Channel length missing for some channels.')
  if (any(map$len <= 0)) {
    warning(sum(map$len <= 0), ' channel(s) have length <= 0; they get a minimal fraction.')
    map$len[map$len <= 0] <- min(map$len[map$len > 0], 1)
  }

  f <- file.path(txt_path, 'aquifer.con')
  if (!file.exists(paste0(f, '.bkp_geomorphic'))) file.copy(f, paste0(f, '.bkp_geomorphic'))
  x <- readLines(paste0(f, '.bkp_geomorphic'))
  hdr <- strsplit(trimws(x[2]), '\\s+')[[1]]
  i_out <- which(hdr == 'out_tot')
  if (length(i_out) != 1L) stop('aquifer.con must have an out_tot field.')
  body <- x[-(1:2)]; body <- body[nzchar(trimws(body))]
  rows <- lapply(strsplit(trimws(body), '\\s+'), function(v) {
    a <- as.integer(v[1])
    m <- map[map$aqu_id == a, ]
    if (!nrow(m)) stop('Aquifer ', a, ' has no channels.')
    fr <- round(m$len / sum(m$len), 6)
    fr[which.max(fr)] <- fr[which.max(fr)] + (1 - sum(fr))   # fractions sum to exactly 1
    v <- v[seq_len(i_out)]; v[i_out] <- as.character(nrow(m))
    links <- paste(sprintf('%-8s%8d%8s%12.6f  ', 'sdc', m$cha_id, 'tot', fr), collapse = '')
    paste0(paste(sprintf('%-12s', v), collapse = ' '), '  ', links)
  })
  cio <- readLines(file.path(txt_path, 'file.cio'))
  cio <- SWATreadR::swat_cio_set(cio, 'link', 2L, 'null')
  writeLines(c(x[1], x[2], unlist(rows)), f)
  writeLines(cio, file.path(txt_path, 'file.cio'))
  cat('route_aquifers_to_channels:', length(rows), 'aquifer(s) ->', nrow(map),
      'channels (aquifer.con, fractions by channel length); aqu_cha.lin switched off\n')
  invisible(map)
}
