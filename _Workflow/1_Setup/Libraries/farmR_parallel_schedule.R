##------------------------------------------------------------------------------
## Parallel scheduling of SWATfarmR management operations
##------------------------------------------------------------------------------
##
## SWATfarmR (4.x) schedules HRUs one after another in a single R process
## (frm$schedule_operations()). Each HRU is scheduled independently, so the
## HRUs can be split over several R worker processes and the results merged
## back into the farmR project. Each worker calls SWATfarmR's scheduler on its
## assigned HRUs.
##
## Splitting rule: HRUs with the same routing unit and land use are always kept
## in the same chunk, because SWATfarmR numbers their schedules
## ('<lu_mgt>_<rtu>_<n>') and with 'n_schedule' re-uses schedules within that
## group.
##
## Usage (in setup_workflow.R, step 16):
##   source(paste0(lib_path, '/farmR_parallel_schedule.R'))
##   schedule_operations_parallel(frm, start_year = start_y, end_year = end_y,
##                                n_cores = farmr_n_cores, seed = farmr_seed)
##   frm$write_operations(start_year = start_y, end_year = end_y)
##
## n_cores <= 1 runs the original serial frm$schedule_operations().
## Scheduled dates are random draws (weighted by weather conditions). With a
## seed the result is reproducible for the same inputs and the same n_cores
## (up to 25 cores the chunking, and thus the result, does not depend on
## n_cores). A parallel run does not reproduce a serial run draw-by-draw.
##------------------------------------------------------------------------------
schedule_operations_parallel <- function(frm, start_year = NULL, end_year = NULL,
                                         n_cores = 1, seed = NULL,
                                         n_schedule = NULL) {
  stopifnot(is.numeric(n_cores), length(n_cores) == 1L, is.finite(n_cores),
            n_cores >= 1, n_cores == floor(n_cores))
  sched_fun <- getFromNamespace('schedule_operation', 'SWATfarmR')

  n_avail <- parallel::detectCores(logical = TRUE)
  if (is.na(n_avail)) n_avail <- 2
  n_cores <- max(1, min(as.integer(n_cores), n_avail - 1))

  data <- frm$.data
  if (!identical(data$meta$project_type, 'environment') && n_cores > 1) {
    warning("Parallel scheduling supports only project_type = 'environment' ",
            "(a 'database' project writes every HRU into one SQLite file). ",
            "Falling back to serial scheduling.")
    n_cores <- 1
  }

  ## ---- serial: original SWATfarmR behaviour --------------------------------
  if (n_cores <= 1) {
    if (!is.null(seed)) set.seed(seed)
    cat('Scheduling operations serially (farmr_n_cores = 1).\n')
    frm$schedule_operations(start_year = start_year, end_year = end_year,
                            n_schedule = n_schedule, replace = 'all')
    return(invisible(frm))
  }

  t_start <- Sys.time()
  mgt_schedule <- data$management$schedule
  if (is.null(mgt_schedule)) stop('No management read yet. Run frm$read_management() first.')

  ## ---- prepare: empty HRU table and checked scheduling years ---------------
  ## Calling the scheduler with an empty management table returns the fresh
  ## 'assigned_hrus' table and the checked 'scheduled_years' without scheduling.
  data_prep <- data
  data_prep$management$schedule <- mgt_schedule[0, , drop = FALSE]
  data_prep$scheduled_operations <- NULL
  prep <- suppressMessages(sched_fun(data_prep, start_year, end_year, n_schedule, 'all'))
  assigned <- prep$assigned_hrus
  sched_years <- prep$scheduled_years
  assigned$schedule <- NA_character_
  assigned$n <- 0
  unit_lbl <- names(assigned)[1]   # 'rtu' for SWAT+

  to_do <- assigned[assigned$lu_mgt %in% unique(mgt_schedule$land_use), ]
  if (nrow(to_do) == 0) stop('No HRU has a land use with a management schedule.')

  ## ---- split into balanced chunks ------------------------------------------
  ## Cost of an HRU ~ number of operation rows of its land use.
  lu_cost <- table(mgt_schedule$land_use)
  grp <- data.frame(key = paste(to_do[[unit_lbl]], to_do$lu_mgt, sep = '\r'),
                    hru = to_do$hru, cost = as.numeric(lu_cost[to_do$lu_mgt]))
  grp_cost <- tapply(grp$cost, grp$key, sum)
  grp_cost <- sort(grp_cost, decreasing = TRUE)
  n_chunks <- min(max(100, 4 * n_cores), length(grp_cost))
  load <- numeric(n_chunks); chunk_of_grp <- integer(length(grp_cost))
  for (g in seq_along(grp_cost)) {           # longest-processing-time first
    k <- which.min(load); chunk_of_grp[g] <- k; load[k] <- load[k] + grp_cost[g]
  }
  names(chunk_of_grp) <- names(grp_cost)
  grp$chunk <- chunk_of_grp[grp$key]
  chunks <- lapply(seq_len(n_chunks), function(k) list(id = k, hrus = grp$hru[grp$chunk == k]))
  chunks <- chunks[order(-load)]             # start the heaviest chunks first

  cat(sprintf('Scheduling operations for %d HRUs in %d chunks on %d cores...\n',
              nrow(to_do), n_chunks, n_cores))

  ## ---- start workers --------------------------------------------------------
  tmp_dir <- tempfile('farmr_par_')
  dir.create(tmp_dir)
  on.exit(unlink(tmp_dir, recursive = TRUE), add = TRUE)
  data_file <- file.path(tmp_dir, 'farmr_data.rds')
  data_w <- data; data_w$scheduled_operations <- NULL
  saveRDS(data_w, data_file, compress = FALSE)
  rm(data_w, data_prep)
  progress_log <- file.path(tmp_dir, 'progress.log')
  worker_log <- file.path(tmp_dir, 'workers.log')
  cat('  progress log:', progress_log, '\n')

  cl <- parallel::makePSOCKcluster(n_cores, outfile = worker_log)
  on.exit(parallel::stopCluster(cl), add = TRUE, after = FALSE)

  parallel::clusterCall(cl, function(lib, f, a, y) {
    .libPaths(lib)
    suppressPackageStartupMessages(requireNamespace('SWATfarmR'))
    assign('.farmr_par', list(data = readRDS(f), assigned = a, years = y), envir = globalenv())
    NULL
  }, .libPaths(), data_file, assigned, sched_years)

  run_chunk <- function(ch, sched_fun, start_year, end_year, n_schedule, seed, log) {
    st <- get('.farmr_par', envir = globalenv())
    data <- st$data
    a <- st$assigned
    a$schedule[!(a$hru %in% ch$hrus)] <- '__farmr_par_other__'
    data$scheduled_operations <- list(assigned_hrus = a, skipped_operations = NULL,
                                      scheduled_years = st$years, schedules = list())
    if (!is.null(seed)) set.seed(seed + ch$id)
    t0 <- Sys.time()
    res <- sched_fun(data, start_year, end_year, n_schedule, 'missing')
    keep <- res$assigned_hrus$hru %in% ch$hrus
    out <- list(id = ch$id,
                assigned = res$assigned_hrus[keep, c('hru', 'schedule', 'n')],
                schedules = res$schedules,
                skipped = res$skipped_operations)
    cat(sprintf('%s chunk %d done: %d HRUs in %.1f min\n', format(Sys.time(), '%H:%M:%S'),
                ch$id, length(ch$hrus), as.numeric(difftime(Sys.time(), t0, units = 'mins'))),
        file = log, append = TRUE)
    out
  }

  environment(run_chunk) <- globalenv()
  res <- parallel::parLapplyLB(cl, chunks, run_chunk, sched_fun = sched_fun,
                               start_year = start_year, end_year = end_year,
                               n_schedule = n_schedule, seed = seed, log = progress_log)

  ## ---- merge -----------------------------------------------------------------
  res <- res[order(vapply(res, `[[`, integer(1), 'id'))]
  a_all <- do.call(rbind, lapply(res, `[[`, 'assigned'))
  idx <- match(a_all$hru, assigned$hru)
  assigned$schedule[idx] <- a_all$schedule
  assigned$n[idx] <- a_all$n

  schedules <- list()
  for (r in res) {   # land uses with fixed dates share one schedule name; keep the first
    new <- setdiff(names(r$schedules), names(schedules))
    schedules[new] <- r$schedules[new]
  }
  skipped <- do.call(rbind, lapply(res, `[[`, 'skipped'))
  if (!is.null(skipped) && nrow(skipped) > 0) {
    skip_file <- file.path(data$meta$project_path, 'farmr_skipped_operations.csv')
    try(utils::write.csv(skipped, skip_file, row.names = FALSE), silent = TRUE)
    warning(nrow(skipped), ' management operations could not be scheduled (no date ',
            'met their conditions) and were skipped; list: ', skip_file, call. = FALSE)
  }

  missing_hrus <- to_do$hru[is.na(assigned$schedule[match(to_do$hru, assigned$hru)])]
  if (length(missing_hrus) > 0) {
    warning(length(missing_hrus), ' HRUs were not scheduled in parallel; ',
            'they are scheduled serially now.')
  }
  missing_sched <- setdiff(na.omit(unique(assigned$schedule)), names(schedules))
  if (length(missing_sched) > 0) {
    stop('Merged result has HRUs pointing to missing schedules: ',
         paste(head(missing_sched, 10), collapse = ', '))
  }

  frm$.data$scheduled_operations <- list(assigned_hrus = assigned,
                                         skipped_operations = skipped,
                                         scheduled_years = sched_years,
                                         schedules = schedules)

  ## Hand back to SWATfarmR: with every HRU scheduled this only checks the
  ## years, schedules any leftover HRU, enables frm$write_operations() and
  ## saves the .farm file.
  finalize <- function() frm$schedule_operations(start_year = start_year, end_year = end_year,
                                                 n_schedule = n_schedule, replace = 'missing')
  if (length(missing_hrus) == 0) suppressMessages(finalize()) else finalize()

  cat(sprintf('Finished parallel scheduling of %d HRUs in %.1f min (%d schedules).\n',
              nrow(to_do), as.numeric(difftime(Sys.time(), t_start, units = 'mins')),
              length(schedules)))
  invisible(frm)
}
