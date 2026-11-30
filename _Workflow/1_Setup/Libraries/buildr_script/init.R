# Script initialization --------------------------------------------
# PLEASE DO NOT CHANGE THESE SETTINGS
# ------------------------------------------------------------------

# Load R functions -------------------------------------------------
## Only source R scripts. Windows/cloud-sync clients may drop hidden files
## (e.g. desktop.ini) into the folder, which are not valid R code.
fns <- sapply(list.files('./functions', pattern = '\\.[Rr]$', full.names = T), source)
rm(fns)

if (isTRUE(get0('buildr_fast_rasters', ifnotfound = FALSE))) {
  calculate_land_connectivity <- calculate_land_connectivity_fast
  check_raster_coverage <- check_raster_coverage_fast
  aggregate_hru_dem_soil <- aggregate_hru_dem_soil_fast
}

if (isTRUE(get0('buildr_print_timing', envir = globalenv(), ifnotfound = FALSE))) {
  for (.fn in c('check_polygon_topology', 'split_land_layer', 'check_line_topology',
                'check_cha_res_connectivity', 'check_land_drain_ids',
                'check_raster_coverage', 'save_dem_slope_raster', 'save_soil_raster',
                'aggregate_hru_dem_soil', 'build_soil_data', 'prepare_terrain_land',
                'calculate_land_connectivity', 'reduce_land_connections',
                'check_infinite_loops', 'resolve_loop_issues',
                'build_water_object_connectivity', 'prepare_water_links',
                'prepare_terrain_water', 'build_landuse', 'build_hru_input',
                'add_wetlands', 'build_cha_input', 'build_res_input',
                'build_rout_con_out', 'build_rout_input', 'build_ls_unit_input',
                'build_single_aquifer_files', 'add_point_sources',
                'create_swatplus_database')) {
    if (exists(.fn, envir = globalenv(), inherits = FALSE) &&
        is.null(attr(get(.fn, envir = globalenv()), 'buildr_timed'))) {
      local({
        f <- get(.fn, envir = globalenv()); nm <- .fn
        w <- function(...) {
          t0 <- Sys.time()
          on.exit(cat(sprintf('  [time] %s: %.2f min\n', nm,
                              as.numeric(difftime(Sys.time(), t0, units = 'mins')))))
          f(...)
        }
        attr(w, 'buildr_timed') <- TRUE
        assign(nm, w, envir = globalenv())
      })
    }
  }
  rm(.fn)
}

# Initialize paths -------------------------------------------------
## The model setup process generates raster and vector data. The paths
## are automatically generated based on the project path and the project
## name. Changing the paths below is not necessary. Keep them as they are.
## 
## 
## Path to data
data_path  <- paste(project_path, project_name, 'data', sep = '/')

## Create data folders
dir.create(paste0(data_path, '/vector'), recursive = T, showWarnings = FALSE)
dir.create(paste0(data_path, '/raster'), recursive = T, showWarnings = FALSE)

# Install and load required R packages -----------------------------
## Check if the installed R version is greater than the required one
check_r_version('4.2.1')

## Install and load R packages
install_load(crayon_1.5.1, dplyr_1.0.10, forcats_0.5.1, ggplot2_3.3.6,
             lubridate_1.8.0, purrr_1.0.0, readr_2.1.2, readxl_1.4.0,
             stringr_1.4.0, tibble_3.1.8, tidyr_1.2.0, vroom_1.5.7)
install_load(sf_1.0-8, sfheaders_0.4.0, lwgeom_0.2-8, terra_1.7-3, 
             whitebox_2.1.5, units_0.8-0)
install_load(DBI_1.1.3, RSQLite_2.2.15)

## Initialize whitebox tools which are used for several 
## raster data analyses
## Initialize whitebox tools which are used for several raster analyses
wbt_exe <- if (exists('wbt_path', inherits = TRUE) && file.exists(wbt_path) &&
               file.info(wbt_path)$size >= 1024) {
  wbt_path
} else {
  list.files(path = find.package("whitebox"), pattern = "whitebox_tools\\.exe$",
             recursive = TRUE, full.names = TRUE)
}

if (length(wbt_exe) == 0) {
  wbt_exe <- list.files(
    path = "C:/Users/",
    pattern = "whitebox_tools\\.exe$",
    recursive = TRUE, full.names = TRUE
  )
}

if (length(wbt_exe) == 0) {
  cat(paste0(
    "The required 'whitebox_tools.exe' file could not be located in\n",
    toString(.libPaths()), " or C:/Users/ directories.\n",
    "If you have not installed the 'whitebox' package, please stop the script,\n",
    "install it, and only then restart the running workflow.\n",
    "Otherwise, a full computer search will be performed.\n"
  ))
  sysdrivereport <- system("wmic logicaldisk get caption", intern = TRUE)
  drives <- paste0(substr(sysdrivereport[-c(1, length(sysdrivereport))], 1, 1), ":/")
  wbt_exe <- list.files(
    path = drives,
    pattern = "whitebox_tools\\.exe$",
    recursive = TRUE, full.names = TRUE
  )
}

if (length(wbt_exe) == 0) {
  stop("'whitebox_tools.exe' file could not be located. Please install WhiteboxTools / whitebox.")
}

# --- ensure EXACTLY ONE exe path ---
wbt_exe <- unique(normalizePath(wbt_exe, winslash = "/", mustWork = FALSE))
wbt_exe <- wbt_exe[file.exists(wbt_exe)]

if (length(wbt_exe) > 1) {
  pkg_root <- normalizePath(find.package("whitebox"), winslash = "/")
  in_pkg <- startsWith(wbt_exe, pkg_root)
  if (any(in_pkg)) wbt_exe <- wbt_exe[in_pkg]

  # pick newest if still multiple
  wbt_exe <- wbt_exe[order(file.info(wbt_exe)$mtime, decreasing = TRUE)][1]
  message("Multiple whitebox_tools.exe found; using: ", wbt_exe)
}

stopifnot(is.character(wbt_exe), length(wbt_exe) == 1, file.exists(wbt_exe))

whitebox::wbt_init(exe_path = wbt_exe)
