# Shared runtime for the updated workflow. Source this before loading SWAT packages.
swat_workflow_root <- function(path = Sys.getenv('SWAT_BUNDLE_ROOT', unset = getwd())) {
  path <- normalizePath(path, winslash = '/', mustWork = TRUE)
  repeat {
    if (dir.exists(file.path(path, '_Workflow'))) return(path)
    parent <- dirname(path)
    if (identical(parent, path)) stop('Run inside the SWAT workflow workspace.')
    path <- parent
  }
}
swat62_library <- Sys.getenv('SWAT_PACKAGE_LIBRARY', file.path(swat_workflow_root(), 'renv/library'))
if (dir.exists(swat62_library)) .libPaths(c(normalizePath(swat62_library), .libPaths()))
swat62_versions <- c(SWATreadR = '0.1.0.9016', SWATrunR = '1.1.0.9020',
  SWATtunR = '0.3.16', SWATdoctR = '0.1.34', SWATfarmR = '4.0.6',
  SWATprepR = '1.0.18', SWATmeasR = '0.9.4')
swat62_require <- function(packages = names(swat62_versions)) {
  for (pkg in packages) {
    installed <- if (requireNamespace(pkg, quietly = TRUE)) as.character(packageVersion(pkg)) else NA_character_
    if (is.na(installed) || installed != swat62_versions[[pkg]]) {
      stop('The portable bundle requires ', pkg, ' ', swat62_versions[[pkg]], '; found ', installed, '.')
    }
  }
}
swat62_executable <- function() {
  root <- swat_workflow_root()
  path <- Sys.getenv('SWATPLUS_EXE')
  if (!nzchar(path)) path <- Sys.getenv('SWAT_EXE')
  if (!nzchar(path)) {
    settings <- file.path(root, '_Workflow', '1_Setup', 'settings.R')
    path <- 'swatplus-62.0.0-create-ifo-win_amd64-Rel.exe'
    for (expr in parse(settings, keep.source = FALSE)) {
      if (is.call(expr) && length(expr) == 3L &&
          (identical(expr[[1]], as.name('<-')) || identical(expr[[1]], as.name('='))) &&
          identical(expr[[2]], quote(swat_exe))) {
        path <- expr[[3]]
        if (!is.character(path) || length(path) != 1L || is.na(path) || !nzchar(path)) {
          stop('Set swat_exe in settings.R to a literal filename or absolute path.')
        }
      }
    }
  }
  if (!grepl('^([A-Za-z]:)?[/\\\\]', path)) path <- file.path(root, 'bin', path)
  swat_check_binary(path)
  normalizePath(path, winslash = '/')
}
swat_check_binary <- function(path) {
  if (!file.exists(path)) stop('Missing executable: ', path)
  if (file.info(path)$size < 1024) stop('Executable is a placeholder or incomplete file: ', path)
  invisible(path)
}
# TRUE if the executable is CREATE build 3 or later. All CREATE builds print
# 'Revision 62.0.0 - CREATE'; 'not_routed' (nutrient routing mass check, fix 3)
# was added in build 3, together with the NaN fix for geomorphic baseflow (fix 12).
swat62_has_create_fixes <- function(path = swat62_executable()) {
  bin <- readBin(path, 'raw', n = file.info(path)$size)
  length(grepRaw('62.0.0 - CREATE', bin, fixed = TRUE)) > 0L &&
    length(grepRaw('not_routed', bin, fixed = TRUE)) > 0L
}
# TRUE if exco point sources carry their load (CREATE build 4, fix 24). The marker is
# a message of the corrected exco_read_om.f90.
swat62_routes_exco <- function(path = swat62_executable()) {
  bin <- readBin(path, 'raw', n = file.info(path)$size)
  length(grepRaw('not found in exco_om', bin, fixed = TRUE)) > 0L
}
swat62_stage_executable <- function(path) {
  path <- normalizePath(path, winslash = '/', mustWork = TRUE)
  exe <- swat62_executable()
  target <- file.path(path, basename(exe))
  existing <- list.files(path, pattern = '\\.exe$', full.names = TRUE,
                         ignore.case = TRUE)
  source_norm <- normalizePath(exe, winslash = '/', mustWork = TRUE)
  existing_norm <- normalizePath(existing, winslash = '/', mustWork = FALSE)
  remove <- existing[existing_norm != source_norm]
  if (length(remove)) unlink(remove, force = TRUE)
  if (any(file.exists(remove))) stop('Could not remove an older executable from ', path)

  target_norm <- normalizePath(target, winslash = '/', mustWork = FALSE)
  if (target_norm != source_norm &&
      !file.copy(exe, target, overwrite = TRUE, copy.date = TRUE)) {
    stop('Could not copy the revision 62 executable to ', path)
  }
  swat_check_binary(target)
  hashes <- unname(tools::md5sum(c(exe, target)))
  if (length(unique(hashes)) != 1L) stop('The staged SWAT+ executable differs from its source.')
  invisible(normalizePath(target, winslash = '/', mustWork = TRUE))
}
swat_run_checked <- function(path, exe, log_name = 'swat62-run.log',
                             echo = getOption('swat62.echo', interactive())) {
  path <- normalizePath(path, winslash = '/')
  exe <- normalizePath(exe, winslash = '/', mustWork = TRUE)
  swat_check_binary(exe)
  swat62_check_channels(path)
  old <- setwd(path)
  on.exit(setwd(old))
  if (isTRUE(echo)) {
    out <- file(log_name, 'wt')
    on.exit(close(out), add = TRUE)
    err <- file(paste0(log_name, '.stderr'), 'wt')
    on.exit(close(err), add = TRUE)
    log_line <- function(con, prefix) function(line, process) {
      writeLines(line, con)
      flush(con)
      cat(prefix, line, '\n', sep = '')
      utils::flush.console()
    }
    status <- processx::run(exe, error_on_status = FALSE,
                            stdout_line_callback = log_line(out, ''),
                            stderr_line_callback = log_line(err, '[stderr] '))$status
  } else {
    status <- system2(exe, stdout = log_name, stderr = paste0(log_name, '.stderr'))
  }
  lines <- readLines(log_name, warn = FALSE)
  if (status != 0L || !any(grepl('Execution successfully completed', lines, fixed = TRUE))) {
    stop('SWAT+ failed (exit ', status, '). See ', file.path(path, log_name))
  }
  diagnostics_path <- file.path(path, 'diagnostics.out')
  if (file.exists(diagnostics_path)) {
    diagnostics <- readLines(diagnostics_path, warn = FALSE)
    unresolved <- diagnostics[grepl('not found in plants.plt database', diagnostics, fixed = TRUE)]
    if (length(unresolved)) {
      stop('SWAT+ completed with unresolved plant names. See ', diagnostics_path)
    }
  }
  invisible(status)
}
## Channel stream order for SWAT+ revision 62 -----------------------------------
## Revision 62 reads the 'order' column of hyd-sed-lte.cha as an integer. A text
## value such as 'null' (written by SWATbuildR / SWAT+ Editor 2.x) makes the read
## of the whole row fail without any message: width, depth and length stay 0, the
## channel is treated as a zero-length "artificial" channel, the channel routine
## is skipped, aquifer flow linked with aqu_cha.lin never enters the channels and
## channel_sd/channel_sdmorph report only the last incoming hydrograph.
## The model uses 'order' as the stream order (index 1..12 of the sediment
## summary by stream order and the 'ch_order' decision table condition).

# Outflow links of a SWAT+ connection file (chandeg.con, reservoir.con).
swat62_con_links <- function(file) {
  lines <- readLines(file, warn = FALSE)[-(1:2)]
  lines <- lines[nzchar(trimws(lines))]
  lapply(strsplit(trimws(lines), '[[:space:]]+'), function(x) {
    out_tot <- suppressWarnings(as.integer(x[13]))
    if (is.na(out_tot) || out_tot < 0L || length(x) < 13 + 4 * out_tot) {
      stop('Unexpected connection line in ', file, ': ', paste(x[1:2], collapse = ' '))
    }
    out <- matrix(x[13L + seq_len(4L * out_tot)], ncol = 4L, byrow = TRUE)
    list(id = as.integer(x[1]), props = x[8], typ = out[, 1], obj = as.integer(out[, 2]))
  })
}

# Strahler stream order of every channel, from the routing in chandeg.con and
# reservoir.con. Reservoirs pass the order on (a lake fed by two streams of the
# same order raises it, exactly like a confluence). Returns a data frame with
# the channel id, its channel-lte.cha pointer and the order.
swat62_channel_order <- function(path) {
  cha <- swat62_con_links(file.path(path, 'chandeg.con'))
  if (!length(cha)) stop('No channel records in chandeg.con.')
  res_file <- file.path(path, 'reservoir.con')
  res <- if (file.exists(res_file)) swat62_con_links(res_file) else list()
  node <- c(paste0('sdc:', vapply(cha, function(x) x$id, 1L)),
            paste0('res:', vapply(res, function(x) x$id, 1L))[seq_along(res)])
  if (anyDuplicated(node)) stop('Duplicated channel or reservoir ids in ', path)
  links <- c(cha, res)
  from <- rep(node, vapply(links, function(x) length(x$typ), 1L))
  to <- if (length(from)) {
    paste0(unlist(lapply(links, function(x) x$typ)), ':',
           unlist(lapply(links, function(x) x$obj)))
  } else character()
  keep <- to %in% node & !duplicated(paste(from, to))
  from <- from[keep]
  to <- to[keep]
  upstream <- split(from, factor(to, levels = node))
  downstream <- split(to, factor(from, levels = node))
  waiting <- lengths(upstream)
  ord <- stats::setNames(rep(NA_integer_, length(node)), node)
  ready <- node[waiting == 0L]
  while (length(ready)) {
    n <- ready[1]
    ready <- ready[-1]
    up <- ord[upstream[[n]]]
    ord[n] <- if (!length(up)) 1L else max(up) + as.integer(sum(up == max(up)) >= 2L)
    for (d in downstream[[n]]) {
      waiting[d] <- waiting[d] - 1L
      if (waiting[d] == 0L) ready <- c(ready, d)
    }
  }
  if (anyNA(ord)) stop('Circular channel/reservoir routing; stream order is undefined: ',
                       paste(utils::head(names(ord)[is.na(ord)], 5), collapse = ', '))
  data.frame(id = vapply(cha, function(x) x$id, 1L),
             props = vapply(cha, function(x) x$props, ''),
             order = unname(ord[seq_along(cha)]), stringsAsFactors = FALSE)
}

# Values of every record of hyd-sed-lte.cha (NULL if no file).
swat62_hydsed_fields <- function(path) {
  file <- file.path(path, 'hyd-sed-lte.cha')
  if (!file.exists(file)) return(NULL)
  lines <- readLines(file, warn = FALSE)[-(1:2)]
  strsplit(trimws(lines[nzchar(trimws(lines))]), '[[:space:]]+')
}
# Current values of the 'order' column of hyd-sed-lte.cha (NULL if no file).
swat62_hydsed_order <- function(path) {
  fields <- swat62_hydsed_fields(path)
  if (is.null(fields)) return(NULL)
  vapply(fields, function(x) x[2], '')
}
# SWAT+ reference values (refdata hyd-sed-lte.cha) of the flood plain and bank
# nutrient columns. SWATbuildR writes the placeholder 1.0 into all five; other
# setup tools omit the columns, which shifts every record into the next line.
swat62_hydsed_reference <- c(fps = '0.00001', fpn = '0.10000', n_conc = '0.00000',
                             p_conc = '0.00000', p_bio = '0.00000')
# Replace whitespace-separated value k of a line and keep the column alignment.
swat62_set_token <- function(line, k, text) {
  pos <- gregexpr('[^[:space:]]+', line)[[1]]
  len <- attr(pos, 'match.length')
  prev_end <- if (k > 1L) pos[k - 1L] + len[k - 1L] - 1L else 0L
  width <- pos[k] + len[k] - 1L - prev_end
  if (k > 1L) width <- max(width, nchar(text) + 1L)
  paste0(substr(line, 1L, prev_end), formatC(text, width = width),
         substr(line, pos[k] + len[k], nchar(line)))
}
swat62_order_valid <- function(x) {
  grepl('^0*([1-9]|1[0-2])$', x)
}

# Stop before a run that would silently drop the channel hydraulics.
swat62_check_channels <- function(path) {
  fields <- swat62_hydsed_fields(path)
  short <- lengths(fields) < 23L
  if (length(fields) && any(short)) {
    stop('hyd-sed-lte.cha: ', sum(short), ' of ', length(fields), ' records have fewer than ',
         'the 23 values SWAT+ revision 62 reads (name, order and 21 parameters), so ',
         'records continue into the next line. Run swat62_migrate_channels("', path, '").')
  }
  ord <- swat62_hydsed_order(path)
  bad <- !swat62_order_valid(ord)
  if (length(ord) && any(bad)) {
    stop('hyd-sed-lte.cha: column "order" must be an integer stream order (1-12) ',
         'for SWAT+ revision 62, found "', ord[bad][1], '" in ', sum(bad), ' of ',
         length(ord), ' rows. With such values the model ignores the channel ',
         'geometry of these rows. Run swat62_migrate_channels("', path, '").')
  }
  invisible(path)
}

# Make hyd-sed-lte.cha readable by SWAT+ revision 62:
# 1. write the Strahler stream order into the 'order' column, unless all orders
#    are already integers 1-12;
# 2. set fps, fpn, n_conc, p_conc and p_bio to the SWAT+ reference values where
#    they are missing or still the SWATbuildR placeholder (all five equal 1).
#    Values that were set to anything else are kept.
# No other column is touched and a second call changes nothing.
swat62_migrate_channels <- function(path) {
  file <- file.path(path, 'hyd-sed-lte.cha')
  fields <- swat62_hydsed_fields(path)
  if (!length(fields)) return(invisible(path))
  complete <- all(lengths(fields) >= 23L)
  if (!complete && !all(lengths(fields) == 18L)) {
    stop('hyd-sed-lte.cha: expected 23 values per record (or 18 without the flood plain ',
         'and bank nutrient columns), found ', paste(sort(unique(lengths(fields))), collapse = ', '), '.')
  }
  lines <- readLines(file, warn = FALSE)
  rows <- which(nzchar(trimws(lines)) & seq_along(lines) > 2L)
  done <- character()

  if (!all(swat62_order_valid(vapply(fields, function(x) x[2], '')))) {
    hyd_order <- swat62_hydsed_stream_order(path)
    value <- unname(hyd_order[vapply(fields, function(x) x[1], '')])
    unused <- sum(is.na(value))
    if (unused) warning(unused, ' record(s) of hyd-sed-lte.cha are not used by any channel; order set to 1.')
    value[is.na(value)] <- 1L
    for (j in seq_along(rows)) lines[rows[j]] <- swat62_set_token(lines[rows[j]], 2L, as.character(value[j]))
    counts <- table(value)
    done <- c(done, paste0('stream order written (', paste0('order ', names(counts), ': ', counts, collapse = ', '), ')'))
  }

  ref <- swat62_hydsed_reference
  if (!complete) {
    lines[rows] <- paste0(sub('[[:space:]]+$', '', lines[rows]), paste(formatC(ref, width = 14L), collapse = ''))
    if (!any(names(ref) %in% strsplit(trimws(lines[2]), '[[:space:]]+')[[1]])) {
      lines[2] <- paste0(sub('[[:space:]]+description[[:space:]]*$|[[:space:]]+$', '', lines[2]),
                         paste(formatC(names(ref), width = 14L), collapse = ''), '  description')
    }
    done <- c(done, paste0('fps, fpn, n_conc, p_conc, p_bio added to ', length(rows), ' records'))
  } else {
    placeholder <- vapply(fields, function(x) {
      v <- suppressWarnings(as.numeric(x[19:23]))
      !anyNA(v) && all(v == 1)
    }, NA)
    for (j in which(placeholder)) {
      for (k in seq_along(ref)) lines[rows[j]] <- swat62_set_token(lines[rows[j]], 18L + k, ref[[k]])
    }
    if (any(placeholder)) {
      done <- c(done, paste0('fps, fpn, n_conc, p_conc, p_bio set to the reference values in ',
                             sum(placeholder), ' records'))
    }
  }

  if (!length(done)) return(invisible(path))
  backup <- paste0(file, '.before-swat62')
  if (!file.exists(backup)) stopifnot(file.copy(file, backup))
  writeLines(lines, file)
  message('hyd-sed-lte.cha: ', paste(done, collapse = '; '), '.')
  swat62_check_channels(path)
}

# Stream order of every hydraulics record of hyd-sed-lte.cha (named by record).
swat62_hydsed_stream_order <- function(path) {
  cha <- swat62_channel_order(path)
  if (max(cha$order) > 12L) stop('Stream order above 12 is not supported by SWAT+ revision 62.')
  # chandeg.con points to channel-lte.cha (by id or name), which names the
  # hydraulics record in hyd-sed-lte.cha.
  lte <- readLines(file.path(path, 'channel-lte.cha'), warn = FALSE)[-(1:2)]
  lte <- strsplit(trimws(lte[nzchar(trimws(lte))]), '[[:space:]]+')
  lte_id <- vapply(lte, function(x) x[1], '')
  lte_name <- vapply(lte, function(x) x[2], '')
  lte_hyd <- vapply(lte, function(x) x[4], '')
  row <- match(cha$props, lte_id)
  row[is.na(row)] <- match(cha$props[is.na(row)], lte_name)
  if (anyNA(row)) stop('chandeg.con refers to channels missing in channel-lte.cha.')
  hyd_order <- tapply(cha$order, lte_hyd[row], max)
  stats::setNames(as.integer(hyd_order), names(hyd_order))
}

swat62_migrate_inputs <- function(path) {
  # Limited to the non-carbon input family used by this workflow. No defaults
  # for unconfigured new physical processes are invented here.
  swat62_require('SWATreadR')
  cio_path <- file.path(path, 'file.cio')
  cio <- readLines(cio_path)
  idx <- grep('^basin[[:space:]]', trimws(cio))
  if (length(idx) != 1L) stop('Missing or ambiguous basin section.')
  fields <- strsplit(trimws(cio[idx]), '[[:space:]]+')[[1]]
  if (length(fields) == 3L) {
    codes <- readLines(file.path(path, fields[2]))
    if (SWATreadR::swat_control_get(codes, 'carbon') != '0') stop('Carbon-enabled input migration requires a configured carbon file.')
    cio[idx] <- paste(c(fields, 'null'), collapse = ' ')
  }
  prt_path <- file.path(path, 'print.prt')
  prt <- readLines(prt_path)
  prt <- sub('\\bdbout\\b', 'use_obj_labels', prt)
  prt <- sub('\\bsoilout\\b', 'crop_yld', prt)
  prt <- prt[!grepl('^region_cha[[:space:]]', trimws(prt))]
  prt <- SWATreadR::swat_control_set(prt, c(use_obj_labels = 'y'))
  plants_path <- file.path(path, 'plants.plt')
  plants <- SWATreadR::read_swat(plants_path)
  for (field in c('days_mat', 'yrs_mat')) {
    if (!field %in% names(plants) || any(!is.finite(plants[[field]]) | plants[[field]] != trunc(plants[[field]]))) {
      stop('Non-integer or missing plant maturity field: ', field)
    }
  }
  for (file in c(cio_path, prt_path, plants_path)) {
    backup <- paste0(file, '.before-swat62')
    if (!file.exists(backup)) stopifnot(file.copy(file, backup))
  }
  writeLines(cio, cio_path)
  writeLines(prt, prt_path)
  SWATreadR::write_swat(plants, plants_path, overwrite = TRUE)
  SWATreadR::swat_migrate_plants_rev62(plants_path)
  swat62_migrate_channels(path)
  invisible(path)
}
swat62_scenario_outputs <- function(path, outflow_reach, calibration = FALSE) {
  prt_path <- file.path(path, 'print.prt')
  prt <- SWATreadR::swat_print_objects(readLines(prt_path), list(
    hru_wb = c('monthly', 'avann'), hru_nb = 'avann', hru_ls = 'avann',
    hru_pw = 'avann', channel_sd = 'avann', reservoir = 'avann'))
  writeLines(prt, prt_path)
  writeLines(c('Selected channel daily output', 'ID OBJ_TYP OBJ_TYP_NO HYD_TYP FILENAME',
    paste(1, 'sdc', outflow_reach, 'tot', 'cha_day.out')), file.path(path, 'object.prt'))
  cio_path <- file.path(path, 'file.cio')
  cio <- SWATreadR::swat_cio_set(readLines(cio_path), 'simulation', 3L, 'object.prt')
  if (calibration) cio <- SWATreadR::swat_cio_set(cio, 'chg', 2L, 'calibration.cal')
  writeLines(cio, cio_path)
}
swat62_run_scenarios <- function(swat_exe = swat62_executable(), base_path,
    scen_output, measure.list, outflow_reach, project_path, measr_name,
    cal_files = character(), n_thread = 4L) {
  swat62_require(c('SWATreadR', 'SWATmeasR'))
  base_path <- normalizePath(base_path, winslash = '/')
  project_path <- normalizePath(project_path, winslash = '/')
  if (!grepl('^([A-Za-z]:|/)', scen_output)) scen_output <- file.path(base_path, scen_output)
  if (dir.exists(scen_output) && length(list.files(scen_output, all.files = TRUE, no.. = TRUE))) {
    stop('Choose a new scenario output directory; existing results are retained: ', scen_output)
  }
  if (any(!grepl('^[A-Za-z0-9_-]+$', measure.list)) || anyDuplicated(measure.list)) stop('Use unique scenario names containing letters, numbers, underscores or hyphens.')
  saved <- readRDS(file.path(project_path, paste0(measr_name, '.measr')))
  locations <- saved$.data$nswrm_definition$nswrm_locations
  unknown <- setdiff(measure.list, c('statusquo', 'all', unique(locations$nswrm)))
  if (length(unknown)) stop('Unknown measures: ', paste(unknown, collapse = ', '))
  if (length(cal_files)) cal_files <- normalizePath(cal_files, winslash = '/', mustWork = TRUE)
  jobs <- expand.grid(measure = measure.list, cal = seq_len(max(1L, length(cal_files))), stringsAsFactors = FALSE)
  for (i in seq_len(nrow(jobs))) {
    path <- file.path(scen_output, '.models', paste0(jobs$measure[i], '_cal', jobs$cal[i]))
    dir.create(path, recursive = TRUE)
    files <- list.files(project_path, full.names = TRUE)
    files <- files[!dir.exists(files) & !grepl('\\.(txt|out|log)$|success\\.fin$', files)]
    auxiliary <- file.path(project_path, 'hru_agr.txt')
    if (file.exists(auxiliary)) files <- c(files, auxiliary)
    stopifnot(all(file.copy(files, path)))
    meas <- SWATmeasR::measr_project$new('swat62_job', path)
    meas$.data$nswrm_definition <- saved$.data$nswrm_definition
    ids <- if (jobs$measure[i] == 'all') locations$id else locations$id[locations$nswrm == jobs$measure[i]]
    if (length(ids)) {
      meas$implement_nswrm(ids)
      meas$write_swat_inputs()
    }
    if (length(cal_files)) stopifnot(file.copy(cal_files[jobs$cal[i]], file.path(path, 'calibration.cal'), overwrite = TRUE))
    swat62_scenario_outputs(path, outflow_reach, length(cal_files) > 0L)
    jobs$path[i] <- normalizePath(path, winslash = '/')
    jobs$output[i] <- if (length(cal_files)) file.path(scen_output, jobs$measure[i], paste0('cal', jobs$cal[i])) else file.path(scen_output, jobs$measure[i])
  }
  swat_exe <- normalizePath(swat_exe, winslash = '/', mustWork = TRUE)
  swat_check_binary(swat_exe)
  worker <- function(i, jobs, exe) {
    swat_run_checked(jobs$path[i], exe)
    dir.create(jobs$output[i], recursive = TRUE)
    files <- list.files(jobs$path[i], pattern = '(_aa\\.txt|_mon\\.txt|_day\\.txt|cha_day\\.out|hru\\.con|hru_agr\\.txt|swat62-run\\.log)$', full.names = TRUE)
    stopifnot(all(file.copy(files, jobs$output[i])))
    data.frame(scenario = jobs$measure[i], calibration = jobs$cal[i], exit_status = 0L, output = jobs$output[i])
  }
  n_thread <- min(as.integer(n_thread), nrow(jobs))
  if (is.na(n_thread) || n_thread < 1L) stop('n_thread must be positive.')
  cl <- parallel::makeCluster(n_thread)
  on.exit(parallel::stopCluster(cl), add = TRUE)
  parallel::clusterExport(cl, c('swat_run_checked', 'swat_check_binary',
    'swat62_check_channels', 'swat62_hydsed_fields', 'swat62_hydsed_order',
    'swat62_order_valid'), envir = environment())
  result <- do.call(rbind, parallel::parLapply(cl, seq_len(nrow(jobs)), worker, jobs, swat_exe))
  readr::write_csv(result, file.path(scen_output, 'runs.csv'))
  invisible(result)
}
