# Channel geometry of SWATbuildR (cha_res.R, channel_characteristics.R) on
# synthetic data, and recognition of the bundled SWAT+ executables.
script <- sub('^--file=', '', grep('^--file=', commandArgs(), value = TRUE))
root <- normalizePath(file.path(dirname(script), '..'), winslash = '/', mustWork = TRUE)
Sys.setenv(SWAT_BUNDLE_ROOT = root)
source(file.path(root, '_Workflow', 'swat62.R'))
suppressPackageStartupMessages({
  library(dplyr); library(tibble); library(sf); library(terra); library(DBI); library(RSQLite)
})
buildr <- file.path(root, '_Workflow', '1_Setup', 'Libraries', 'buildr_script', 'functions')
for (f in c('channel_characteristics.R', 'cha_res.R')) source(file.path(buildr, f))

test_channel_geometry <- function() {
  same <- function(x, y) isTRUE(all.equal(x, y, tolerance = 1e-6))

  # Area in m2: 100 km2 -> 10 000 ha and the USA equations with A in km2
  g <- calc_wd(100e6)
  stopifnot(same(g$contr_area, 1e4), same(g$width, 2.70 * 100^0.352), same(g$depth, 0.30 * 100^0.213))
  g <- calc_wd(1e6, a_wd = 5, b_wd = 0.5, wd_mult = 2, min_area_km2 = 4)
  stopifnot(same(g$width, 20), same(g$contr_area, 100))

  # Network: HRU 1 (1 km2) -> HRU 2 (1 km2) -> channel 1 -> reservoir 1 <-> reservoir 2,
  # reservoir 1 (higher) -> channel 2; HRU 3 (1 km2) -> reservoir 1 (id -10001).
  tmp <- tempfile('swat62-channel-')
  dir.create(file.path(tmp, 'vector'), recursive = TRUE)
  on.exit(unlink(tmp, recursive = TRUE), add = TRUE)
  square <- function(x) st_polygon(list(rbind(c(x, 0), c(x + 1000, 0), c(x + 1000, 1000), c(x, 1000), c(x, 0))))
  st_write(st_sf(id = 1:3, geometry = st_sfc(lapply(c(0, 1000, 2000), square), crs = 3067)),
           file.path(tmp, 'vector', 'hru.shp'), quiet = TRUE)
  db <- dbConnect(SQLite(), file.path(tmp, 'tables.sqlite'))
  dbWriteTable(db, 'rtu.connect_ids', data.frame(id_from = 1:3, id_to = c(2, -1, -10001), flow_frc = 1))
  dbWriteTable(db, 'cha.chandeg_con_out', data.frame(chandeg_con_id = 1, obj_typ = 'res', obj_id = 1, frac = 1))
  dbWriteTable(db, 'res.reservoir_con_out', data.frame(
    reservoir_con_id = c(1, 1, 2), obj_typ = c('res', 'sdc', 'res'), obj_id = c(2, 2, 1), frac = c(0.5, 0.5, 1)))
  dbWriteTable(db, 'res.terrain', data.frame(id = 1:2, elev = c(10, 9), area = c(100, 100)))
  dbDisconnect(db)
  area <- network_contributing_area(tmp, 1:2)$area_m2
  # channel 1: HRU 1 + 2; channel 2: half of (channel 1 + HRU 3 + reservoir 1)
  stopifnot(same(area, c(2e6, 2e6)))

  # Slope of the original DEM: 0.002 along a 500 m channel, NA for a 15 m channel
  dem <- rast(xmin = 0, xmax = 600, ymin = 0, ymax = 100, resolution = 5, crs = 'EPSG:3067')
  dem <- init(dem, 'x') * 0.002
  line <- function(x1, x2) st_linestring(rbind(c(x1, 50), c(x2, 50)))
  cha <- st_sf(id = 1:2, geometry = st_sfc(line(50, 550), line(50, 65), crs = 3067))
  slope <- channel_dem_slope(cha, dem)
  stopifnot(abs(slope[1] - 0.002) < 1e-4, is.na(slope[2]))
  stopifnot(same(channel_sinuosity(cha), c(1.05, 1.05)))

  # Default executable is CREATE build 4; the official one lacks the fixes
  official <- file.path(root, 'bin', 'swatplus-62-ifo-win_amd64-Rel.exe')
  stopifnot(swat62_has_create_fixes(), !swat62_has_create_fixes(official),
            swat62_routes_exco(), !swat62_routes_exco(official))
  cat('OK: channel width, depth, drainage area, slope and executable check.\n')
}

test_channel_geometry()
