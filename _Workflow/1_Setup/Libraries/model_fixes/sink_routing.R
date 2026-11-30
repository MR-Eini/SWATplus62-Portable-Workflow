## =============================================================================
## sink_routing.R
##
## Routing units (RU) that have no surface or lateral outflow after SWATbuildR
## (only an 'rhg' link to the aquifer) lose all their runoff in SWAT+: water and
## nutrients disappear from the balance. This function sends the total outflow
## ('tot') of such RUs to the aquifer, from where it returns to the channels as
## groundwater flow. With zonal aquifers (step 5d) the link is redirected to the
## aquifer of the RU's zone afterwards, so run this step first.
##
## Works on the project database (.sqlite): run after SWATbuildR (steps 2-5b)
## and before write.exe (step 6). Safe to run more than once.
##
## Use in setup_workflow.R, step 5c:
##   source(file.path(lib_path, 'model_fixes/sink_routing.R'))
##   fix_sink_routing(db_path)
##
## Note: an aquifer only receives water and nitrate from an inflow hydrograph;
## other nutrient forms of this runoff are not carried into the aquifer.
## =============================================================================

fix_sink_routing <- function(db_path, aqu_id = 1L, write_report = TRUE) {
  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(db))
  rc  <- DBI::dbReadTable(db, 'rout_unit_con')
  out <- DBI::dbReadTable(db, 'rout_unit_con_out')

  surf <- out$hyd_typ %in% c('tot', 'sur', 'lat')
  sinks <- setdiff(rc$id, out$rtu_con_id[surf])
  if (!length(sinks)) {
    cat('fix_sink_routing: no routing units without outflow - nothing to change.\n')
    return(invisible(integer(0)))
  }
  ord <- tapply(out$order, out$rtu_con_id, max)
  new <- data.frame(
    id = max(c(0, out$id)) + seq_along(sinks),
    order = as.integer(ord[as.character(sinks)]) + 1L,
    obj_typ = 'aqu', obj_id = aqu_id, hyd_typ = 'tot', frac = 1,
    rtu_con_id = sinks)
  new$order[is.na(new$order)] <- 1L
  DBI::dbAppendTable(db, 'rout_unit_con_out', new[, names(out)])

  area <- sum(rc$area[rc$id %in% sinks])
  cat('fix_sink_routing:', length(sinks), 'routing units without outflow (', round(area), 'ha )',
      '-> total outflow sent to aquifer', aqu_id, '\n')
  if (write_report) {
    f <- file.path(dirname(db_path), 'fix_sink_routing_report.csv')
    utils::write.csv(data.frame(rtu_con_id = sinks,
                                area_ha = rc$area[match(sinks, rc$id)]),
                     f, row.names = FALSE)
    cat('  list of routing units:', f, '\n')
  }
  invisible(sinks)
}
