## =============================================================================
## reservoirs.R
##
## Helper for step 17 (closed reservoirs) of setup_workflow.R.
##
## Reservoirs without a surface outlet ("closed" reservoirs; in SWATbuildR every
## lake that no channel crosses) lose water in two ways in SWAT+ rev 62.0.0
## (checked in src/res_control.f90):
##   1. Seepage (240 * k * area, lines ~164-190) is subtracted from the
##      reservoir storage but without gwflow it is not added to any aquifer, so
##      the water leaves the model. The original workflow sets k = 0.1 for these
##      reservoirs.
##   2. A reservoir has two hydrographs, hd(1) = 'tot' and hd(2) = 'rhg', but
##      only hd(1) is filled, so an 'rhg' link from a reservoir to an aquifer
##      carries no water.
## The workflow therefore sends the water of a closed reservoir to its aquifer
## as a 'tot' link, with a decision table that releases the volume above the
## principal volume (pvol) over a number of days, and sets k = 0.
## With the link and the release rule the water stays in the model and recharges
## the aquifer; the reservoir itself keeps its principal volume.
## =============================================================================

## Remove reciprocal reservoir links, retaining the downhill direction.
fix_reciprocal_reservoir_links <- function(db_path) {
  db <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(db))
  reservoirs <- DBI::dbReadTable(db, 'reservoir_con')
  outlets <- DBI::dbReadTable(db, 'reservoir_con_out')
  links <- outlets[outlets$obj_typ %in% 'res', ]
  reciprocal <- paste(links$reservoir_con_id, links$obj_id) %in%
    paste(links$obj_id, links$reservoir_con_id)
  links <- links[reciprocal, ]
  if (!nrow(links)) return(invisible(links))

  from <- match(links$reservoir_con_id, reservoirs$id)
  to <- match(links$obj_id, reservoirs$id)
  elev <- reservoirs$elev
  area <- reservoirs$area
  keep <- elev[from] > elev[to] | (elev[from] == elev[to] &
    (area[from] < area[to] | (area[from] == area[to] & links$reservoir_con_id < links$obj_id)))
  if (anyNA(keep)) stop('Missing elevation, area or IDs for a reciprocal reservoir link.')
  removed <- links[!keep, ]
  DBI::dbWithTransaction(db, {
    DBI::dbExecute(db, 'DELETE FROM reservoir_con_out WHERE id = ?', params = list(removed$id))
    for (id in unique(removed$reservoir_con_id)) {
      remaining <- DBI::dbGetQuery(db, paste(
        'SELECT id, frac FROM reservoir_con_out',
        'WHERE reservoir_con_id = ? ORDER BY "order"'
      ), params = list(id))
      if (!nrow(remaining)) next
      total <- sum(remaining$frac)
      if (!is.finite(total) || total <= 0) stop('Invalid outflow fractions for reservoir ', id)
      DBI::dbExecute(db, 'UPDATE reservoir_con_out SET "order" = ?, frac = ? WHERE id = ?',
                     params = list(seq_len(nrow(remaining)), remaining$frac / total, remaining$id))
    }
  })
  message('Removed ', nrow(removed), ' reciprocal reservoir outlet link(s).')
  invisible(removed)
}

## Adds a one-condition decision table to res_rel.dtl (once):
##   if vol > lim_var -> one release action.
## For closed reservoirs: name 'seep_aqu', lim_var 'pvol', option 'days',
## const = number of days, const2 = 1, fp = 'pvol' (release water above pvol
## within 'const' days).
add_reservoir_release_table <- function(dtl_file, name = 'seep_aqu', lim_var = 'pvol',
                                        act_name = 'to_aquifer', option = 'days',
                                        const = 30, const2 = 1, fp = 'pvol') {
  if (!file.exists(dtl_file)) stop('res_rel.dtl not found: ', dtl_file)
  if (!is.numeric(const) || length(const) != 1L || !is.finite(const) || const <= 0) {
    stop('Reservoir release days must be positive.')
  }
  x <- readLines(dtl_file)
  if (any(grepl(paste0('^', name, '\\s'), x))) return(invisible(FALSE))
  n <- suppressWarnings(as.integer(trimws(x[2])))
  if (is.na(n)) stop('res_rel.dtl: line 2 should hold the number of tables.')
  x[2] <- as.character(n + 1L)
  if (nzchar(trimws(x[length(x)]))) x <- c(x, '')
  tbl <- c(
    sprintf('%-20s %9s %9s %9s  ', 'name', 'conds', 'alts', 'acts'),
    sprintf('%-20s %9d %9d %9d  ', name, 1L, 1L, 1L),
    sprintf('%-20s %10s %9s %17s %17s %13s %9s  ', 'var', 'obj', 'obj_num', 'lim_var', 'lim_op', 'lim_const', 'alt1'),
    sprintf('%-20s %10s %9d %17s %17s %13.5f %9s  ', 'vol', 'res', 0L, lim_var, '*', 1, '>'),
    sprintf('%-20s %10s %9s %17s %17s %13s %13s %17s %-8s', 'act_typ', 'obj', 'obj_num', 'name', 'option', 'const', 'const2', 'fp', 'outcome'),
    sprintf('%-20s %10s %9d %17s %17s %13.5f %13.5f %17s  %s   ', 'release', 'res', 0L, act_name, option, const, const2, fp, 'y'),
    '')
  writeLines(c(x, tbl), dtl_file)
  invisible(TRUE)
}
