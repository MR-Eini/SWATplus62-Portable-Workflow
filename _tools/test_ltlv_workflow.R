script <- sub('^--file=', '', grep('^--file=', commandArgs(), value = TRUE))
root <- normalizePath(file.path(dirname(script), '..'), winslash = '/', mustWork = TRUE)
Sys.setenv(SWAT_BUNDLE_ROOT = root)
source(file.path(root, '_Workflow', 'swat62.R'))
helpers <- file.path(root, '_Workflow', '1_Setup', 'Libraries', 'model_fixes')
source(file.path(helpers, 'reservoirs.R'))
source(file.path(helpers, 'sink_routing.R'))
source(file.path(helpers, 'aquifers.R'))
source(file.path(dirname(helpers), 'farmR_input', 'functions_write_SWATfarmR_input.R'))

test_ltlv_workflow <- function() {
  tmp <- tempfile('swat62-workflow-')
  dir.create(tmp)
  on.exit(unlink(tmp, recursive = TRUE), add = TRUE)

  # Two headwaters meet in a reservoir and continue to the outlet.
  connection <- function(id, props, target = '') {
    paste(id, paste0('obj', id), '0 1 0 0 0', props, '0 0 0 0',
          as.integer(nzchar(target)), target)
  }
  writeLines(c('title', 'header', connection(1, 'cha1', 'res 1 tot 1'),
               connection(2, '2', 'res 1 tot 1'), connection(3, 'cha3')),
             file.path(tmp, 'chandeg.con'))
  writeLines(c('title', 'header', connection(1, 'res1', 'sdc 3 tot 1')),
             file.path(tmp, 'reservoir.con'))
  writeLines(c('title', 'header', '1 cha1 ini hyd1', '2 cha2 ini hyd2',
               '3 cha3 ini hyd3'), file.path(tmp, 'channel-lte.cha'))
  hyd <- file.path(tmp, 'hyd-sed-lte.cha')
  row <- function(id) paste(c(paste0('hyd', id), 'null', rep('0', 16)), collapse = ' ')
  original <- c('title', 'name order existing_parameters description',
                vapply(1:3, row, character(1)))
  writeLines(original, hyd)
  stopifnot(inherits(try(swat62_check_channels(tmp), silent = TRUE), 'try-error'))
  swat62_migrate_channels(tmp)
  stopifnot(identical(swat62_hydsed_order(tmp), c('1', '1', '2')),
            identical(readLines(paste0(hyd, '.before-swat62')), original),
            all(lengths(swat62_hydsed_fields(tmp)) == 23L))
  migrated <- readLines(hyd)
  swat62_migrate_channels(tmp)
  stopifnot(identical(readLines(hyd), migrated))

  db_path <- file.path(tmp, 'project.sqlite')
  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(db), add = TRUE, after = FALSE)
  DBI::dbWriteTable(db, 'reservoir_con', data.frame(id = 1:2, elev = 3:2, area = 1))
  DBI::dbWriteTable(db, 'reservoir_con_out', data.frame(
    id = 1:3, reservoir_con_id = c(1L, 2L, 2L), obj_id = c(2L, 1L, 3L),
    obj_typ = c('res', 'res', 'sdc'), order = c(1L, 1L, 2L), frac = c(1, 0.2, 0.8)
  ))
  stopifnot(identical(fix_reciprocal_reservoir_links(db_path)$id, 2L))
  out <- DBI::dbReadTable(db, 'reservoir_con_out')
  stopifnot(identical(out$id, c(1L, 3L)), all(out$order == 1L), all(out$frac == 1),
            nrow(fix_reciprocal_reservoir_links(db_path)) == 0L)

  DBI::dbWriteTable(db, 'rout_unit_con', data.frame(id = 1:3, area = 1))
  DBI::dbWriteTable(db, 'rout_unit_con_out', data.frame(
    id = 1:2, order = 1L, obj_typ = c('aqu', 'sdc'), obj_id = 1L,
    hyd_typ = c('rhg', 'lat'), frac = 1, rtu_con_id = 1:2
  ))
  stopifnot(identical(fix_sink_routing(db_path, write_report = FALSE), c(1L, 3L)),
            length(fix_sink_routing(db_path, write_report = FALSE)) == 0L)

  DBI::dbWriteTable(db, 'aquifer_aqu', data.frame(id = 1L, name = 'aqu1', alpha_bf = 0.05, spec_yld = 0.01))
  stopifnot(inherits(try(set_aquifer_parameters(db_path, list(alpha_bf = 0.1, spec_yld = Inf)),
                         silent = TRUE), 'try-error'),
            DBI::dbReadTable(db, 'aquifer_aqu')$alpha_bf == 0.05)
  set_aquifer_parameters(db_path, list(alpha_bf = 0.10))
  stopifnot(DBI::dbReadTable(db, 'aquifer_aqu')$alpha_bf == 0.10)

  zone_file <- file.path(tmp, 'zones.gpkg')
  zones <- sf::st_as_sf(data.frame(
    aqu_id = 1:2,
    shape = c('POLYGON ((-1 -1, 1 -1, 1 1, -1 1, -1 -1))',
              'POLYGON ((2 -1, 4 -1, 4 1, 2 1, 2 -1))')
  ), wkt = 'shape', crs = 4326)
  suppressMessages(sf::st_write(zones, zone_file, quiet = TRUE))
  DBI::dbWriteTable(db, 'rout_unit_con', data.frame(
    id = 1:3, area = 1, lon = c(0, 3, 3), lat = 0, elev = 5, wst_id = 1L
  ), overwrite = TRUE)
  DBI::dbWriteTable(db, 'reservoir_con', data.frame(
    id = 1:2, lon = c(0, 3), lat = 0
  ), overwrite = TRUE)
  DBI::dbWriteTable(db, 'chandeg_con', data.frame(id = 1:2, lon = c(0, 3), lat = 0))
  DBI::dbWriteTable(db, 'aquifer_con', data.frame(
    id = 1L, name = 'aqu1', aqu_id = 1L, area = 3, lat = 0, lon = 0, elev = 5, wst_id = 1L
  ))
  DBI::dbWriteTable(db, 'aquifer_con_out', data.frame(id = integer()))
  stopifnot(inherits(try(build_zonal_aquifers(db_path, zone_file, list(unknown = 1)),
                         silent = TRUE), 'try-error'),
            !DBI::dbExistsTable(db, 'zonal_aqu_template'),
            nrow(DBI::dbReadTable(db, 'aquifer_con')) == 1L)
  for (attempt in 1:2) {
    report <- build_zonal_aquifers(db_path, zone_file, data.frame(aqu_id = 2L, alpha_bf = 0.2))
    stopifnot(all(report$n_cha == 1), all(report$n_ru == c(1, 2)),
              all(DBI::dbReadTable(db, 'aquifer_aqu')$alpha_bf == c(0.1, 0.2)),
              identical(reservoir_aquifer_ids(db_path, 1:2), 1:2))
  }

  dtl <- file.path(tmp, 'res_rel.dtl')
  writeLines(c('title', '0'), dtl)
  stopifnot(add_reservoir_release_table(dtl), readLines(dtl)[2L] == '1',
            !add_reservoir_release_table(dtl))

  perennial <- c('ley_st', 'ley_end', 'ley_1yr')
  rotated <- function(crops) {
    unlist(assign_perennial_roles(as.data.frame(as.list(crops)), perennial), use.names = FALSE)
  }
  stopifnot(identical(rotated(c('ley', 'corn', 'ley')), c('ley_end', 'corn', 'ley_st')),
            identical(rotated(c(NA_character_, 'ley')), c(NA_character_, 'ley_1yr')),
            identical(rotated(c('ley', 'ley')), c('ley', 'ley')))

  cat('OK: channel migration, reservoir and sink routing, zonal aquifers and perennial rotations.\n')
}

test_ltlv_workflow()
