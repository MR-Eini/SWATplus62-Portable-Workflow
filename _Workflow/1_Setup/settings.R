##------------------------------------------------------------------------------
## General settings 
##------------------------------------------------------------------------------

## SWAT+ executable name in the bundle's bin folder, or an absolute path.
## SWATPLUS_EXE or SWAT_EXE can override this setting for one session.
## Default: SWAT+ 62.0.0 CREATE build 5 (release v62.0.0-create.5 of
## https://github.com/MR-Eini/swatplus-62-create). The official revision 62
## executable is also in bin: "swatplus-62-ifo-win_amd64-Rel.exe".
swat_exe <- "swatplus-62.0.0-create-ifo-win_amd64-Rel.exe"

## Folder names

## Folder for saving results
res_path <- "Temp"
## Data folder
data_path <- "Data"
## Scripts folder
lib_path <- "Libraries"

##Starting year for model setup
st_year <-  2004
##End year for the model setup
end_year <- 2023

## Paths to input data

## Path to weather data
## Description of functions and how data example was prepared is on this webpage
## https://biopsichas.github.io/SWATprepR/articles/weather.html
# weather_path <- paste0(data_path, '/for_prepr/weather_data_mini_model.xlsx')

weather_path <- paste0(data_path, '/for_prepr/met_int.rds')
## EPSG code of the station coordinates, only used if weather_path is an *.xlsx template
weather_epsg <- 4326


## Path to point data
## Description of functions and how data example was prepared is on this webpage
## https://biopsichas.github.io/SWATprepR/articles/psources.html

pnt_path <- paste0(data_path, '/for_prepr/pnt_data.xlsx')
## EPSG code of the columns Long (easting) and Lat (northing) in pnt_data.xlsx
pnt_epsg <- 4326
## Point sources farther than pnt_max_dist [m] from a channel line are left out. Inf = keep all
pnt_max_dist <- Inf

## Atmospheric deposition configuration. Choose one mode explicitly:
##   "none" - do not add atmospheric deposition;
##   "file" - read a catchment-specific CSV from atmo_dep_file;
##   "emep" - extract the catchment from one NetCDF source per year.
## With "emep", the tested official 2025 Reporting source is used by default.
## SWAT_ATMO_DEP_NETCDF may override it with a template containing {year} and
## optionally {timestep}.
atmo_dep_mode <- Sys.getenv('SWAT_ATMO_DEP_MODE', unset = 'emep')
atmo_dep_file <- Sys.getenv('SWAT_ATMO_DEP_FILE', unset = '')
atmo_dep_netcdf_source <- Sys.getenv('SWAT_ATMO_DEP_NETCDF', unset = '')
atmo_dep_download_timestep <- 'year'
atmo_dep_model_timestep <- 'annual'

## Other settings

## For scripts to get to work directory of setup_workflow.R
out_path <- "../../"

## Soluble phosphorus to be written in nutrients.sol (current version of 
## workflow changes singe value for all catchment)
lab_p <- "40.4000"

##------------------------------------------------------------------------------
## SWATbuilder settings 
##------------------------------------------------------------------------------

buildr_data <- paste0(data_path, "/for_buildr/")

# Set input/output paths -------------------------------------------
#
# Project path (where output files are saved) ----------------------
project_path <- paste0(out_path, res_path, '/buildr_project')
project_name <- 'Mini_CREATE'

# Path of the TxtInOut folder (project folder where the SWAT+ text
# files are written with the SWAT+Editor)
txt_path <- paste0(project_path, "/", project_name, "/txt")

# Input data -------------------------------------------------------
## DEM raster layer path
dem_path <- paste0(out_path, buildr_data, 'DEM1.tif')

##Soil raster layer and soil tables paths
soil_layer_path  <- paste0(out_path, buildr_data, 'soil1.tif')
soil_lookup_path <- paste0(out_path, buildr_data, 'Soil_SWAT_cod.csv')
soil_data_path   <- paste0(out_path, buildr_data, 'usersoil_lrew.csv')

## Land input vector layer path
# land_path <- paste0(out_path, buildr_data, 'land.shp')
land_path <- paste0(out_path, buildr_data, 'land1.shp')

## Channel input vector layer path 
channel_path <- paste0(out_path, buildr_data, 'river1.shp')


## Catchment boundary vector layer path, all layers will be masked by the
## basin boundary
basin_path <- bound_path <- paste0(out_path, buildr_data, 'basin1.shp')

## Path to point source location layer
point_path <- NULL
# point_path <- paste0(out_path, buildr_data, 'WWTP.shp')

# Settings ---------------------------------------------------------
## Project layers
## The input layers might be in different coordinate reference systems (CRS). 
## It is recommended to project all layers to the same CRS and check them
## before using them as model inputs. The model setup process checks if 
## the layer CRSs differ from the one of the basin boundary. By setting 
## 'proj_layer <- TRUE' the layer is projected if the CRS is different.
## If FALSE different CRS trigger an error.
project_layer <- TRUE

## Set the outlet point of the catchment
## Either define a channel OR a reservoir as the final outlet
## If channel then assign id_cha_out with the respective id from the 
## channel layer:
id_cha_out <- 5

## If reservoir then assign the respective id from the land layer to
##  id_res_out, otherwise leave as set
id_res_out <- NULL

## Threshold to eliminate land object connectivities with flow fractions
## lower than 'frc_thres'. This is necessary to i) simplify the connectivity
## network, and ii) to reduce the risk of circuit routing between land 
## objects. Circuit routing will be checked. If an error due to circuit 
## routing is triggered, then 'frc_thres' must be increased to remove 
## connectivities that may cause this issue.
frc_thres <- 0.4

## Number of CPU cores for the parallel parts of the model setup (buildR
## infinite loop check). 1 = original serial code. Capped at available cores - 1.
buildr_n_cores <- 1
## Raster-wide connectivity and coverage calculations can require several GB of RAM.
buildr_fast_rasters <- FALSE
## Print the run time of each buildR step (does not change any result).
buildr_print_timing <- FALSE

## Define wetland land uses. Default the wetland land uses from the SWAT+ 
## plants.plt data base are defined as wetland land uses. Wetland land uses
## should only be changed by the user if individual wetland land uses were 
## defined in the plant data base.
wetland_landuse <- c('wehb', 'wetf', 'wetl', 'wetn')

## Maximum distance of a point source to a channel or a reservoir to be included
## as a point source object (recall) in the model setup
max_point_dist <- 500 #meters


##------------------------------------------------------------------------------
## Optional model-structure changes
##------------------------------------------------------------------------------
## Every option is read with a default, so the workflow also runs if one is
## missing; the defaults are the values written below. Descriptions are in the
## headers of Libraries/buildr_script/functions/zz_network_fixes.R and of the
## scripts in Libraries/model_fixes/.

## --- Land object routing in SWATbuildR (step 2; Libraries/buildr_script/
##     functions/zz_network_fixes.R) -------------------------------------------
## Repair land objects that lose their only outflow when opposite connections
## a->b and b->a are netted. Objects without outflow lose all their runoff.
buildr_fix_sinks <- FALSE
## Fill depressions with a gradient imposed on flat areas (no flat areas without
## a D8 flow direction). FALSE = original Wang & Liu filling.
buildr_fix_flats <- FALSE
## Optional: line layer of small streams / ditches missing from the channel layer.
## They are burnt into the DEM before depression filling, only to compute the
## connectivity (HRU slopes still come from the original DEM). NULL = no burning.
buildr_stream_burn_path   <- NULL
# buildr_stream_burn_path <- paste0(out_path, buildr_data, 'streams.gpkg')
buildr_stream_burn_depth  <- 2      # [m]
## Optional: keep only lines with these values of an attribute (NULL = all lines)
buildr_stream_burn_field  <- NULL   # e.g. 'type'
buildr_stream_burn_values <- NULL   # e.g. c(1, 2, 3)

## --- Channel geometry and slope in SWATbuildR (step 2; Libraries/buildr_script/
##     functions/cha_res.R) ------------------------------------------------------
## Width = lup_cha_wd_a * A^lup_cha_wd_b and depth = lup_cha_dp_a * A^lup_cha_dp_b
## [m], A = drainage area in km2, accumulated along the object connections.
## Defaults: USA equations (https://doi.org/10.1111/jawr.12282). Replace them with
## regional equations if you have measured cross sections.
lup_cha_wd_a <- 2.70
lup_cha_wd_b <- 0.352
lup_cha_dp_a <- 0.30
lup_cha_dp_b <- 0.213
## Multipliers of width and depth, and the smallest area [km2] used in the equations
lup_cha_wd_mult <- 1
lup_cha_dp_mult <- 1
lup_cha_geom_amin_km2 <- 0
## Channel parameters of hyd-sed-lte.cha, named as SWAT+ rev 62 reads them
lup_cha_mann         <- 0.05   # Manning's n
lup_cha_cov          <- 0.005  # bank vegetation cover (0-1)
lup_cha_vcr_coef     <- 1      # factor of the critical velocity for bank erosion
lup_cha_bankfull_flo <- 1      # factor of the bankfull flow
lup_cha_n_conc       <- 0      # N, P and bioavailable P in the channel banks
lup_cha_p_conc       <- 0
lup_cha_p_bio        <- 0
## Channel slope: filling/breaching the DEM can flatten whole channels. Channels
## with a slope below cha_slope_dem_below get the slope of the original DEM.
cha_slope_dem       <- 'dem.tif'  # 'none' = always use the filled/breached DEM
cha_slope_dem_below <- 1e-4       # Inf = use the original DEM for all channels
cha_slope_frac      <- 0.2        # share of the length averaged at each channel end
cha_min_slope       <- 1e-4       # lower limit of the slope from the original DEM

## --- Aquifers (steps 5c, 5d, 9; Libraries/model_fixes/) ----------------------
## Routing units that still have no outflow after SWATbuildR: send their total
## outflow to the aquifer instead of losing it. FALSE = this water leaves the model.
fix_sinks_to_aquifer <- TRUE
## How aquifer outflow reaches the channels:
##   'con'        aquifer.con, fractions proportional to channel length (default;
##                works with the official and the CREATE executable)
##   'geomorphic' SWATbuildR approach (aqu_cha.lin). With the official revision 62
##                executable a channel without inflow becomes NaN and the water
##                downstream is lost; use it only with CREATE build 3 or later.
##                Step 9 warns if swat_exe does not contain the CREATE fixes.
aquifer_routing <- 'con'
## Optional zonal aquifers: polygon layer with an integer column aqu_id = 1..N.
## NULL = one aquifer for the whole catchment (SWATbuildR default).
aquifer_zones_path <- NULL
# aquifer_zones_path <- paste0(out_path, buildr_data, 'aquifer_zones.gpkg')
## Optional aquifer parameters (columns of aquifer_aqu) that replace the SWATbuildR
## defaults (alpha_bf 0.048, spec_yld 0.003, dep_wt 10 m, ...). Either a named list
## for all aquifers or a data.frame with a column aqu_id for selected aquifers.
## NULL = keep the defaults. Check the starting values against the hydrogeology
## of your catchment: with the defaults the aquifer storage can vary very strongly
## between seasons (low specific yield, shallow water table).
aquifer_params <- NULL
# aquifer_params <- list(alpha_bf = 0.01, spec_yld = 0.1)
# aquifer_params <- data.frame(aqu_id = 1:2, alpha_bf = c(0.01, 0.02), spec_yld = c(0.1, 0.05))

## --- Closed reservoirs (step 17; Libraries/model_fixes/reservoirs.R) ---------
## Reservoirs without a surface outlet release the volume above the principal
## volume to their aquifer ('tot' link, decision table 'seep_aqu', k = 0).
## FALSE = original treatment ('rhg' link, no release, k = 0.1), in which
## seepage water leaves the model.
closed_reservoirs_to_aquifer <- TRUE
## Number of days over which the volume above the principal volume is released
closed_res_release_days <- 30


##------------------------------------------------------------------------------
## SWATfarmR'er input script settings 
##------------------------------------------------------------------------------

farmr_i_data <- paste0(data_path, "/for_farmr_input/")

# Define input files------------------------------------------------------------

# land-use crop map shapefile
##### IMPORTANT: if the agrl has drainage: agrl142 should be agrl142_drn in type
# lu_shp <- paste0(out_path, farmr_i_data, 'crops1.shp') 

lu_csv <- paste0(out_path, farmr_i_data, 'crops1.csv') 

# crop management .csv table
mgt_csv <- paste0(out_path, farmr_i_data, 'mgt_crops.csv') 
# generic land use management .csv table
lu_generic_csv <- paste0(out_path, farmr_i_data, 'mgt_generic.csv')


## Simulation period
start_y <- st_year #starting year (consider at least 3 years for warm-up!)
end_y <- end_year #ending year

## Prefix of cropland hrus (all names of hrus with a crop rotation must begin
## with this prefix in column 'lu' of your land use map)
hru_crops <- 'agrl'

## Multi-year farmland grass
## Did you define any multi-year farmland grass schedules? 'y' (yes), 'n' (no)
m_yr_sch_existing <- 'n'

## If yes, define also the following variables. If not, skip next four lines
crop_myr <- 'fesc' # prefix of multi-year schedules in management file
## multiple entries should have the same number of characters, 
## e.g.: crop_myr <- c('akgs', 'bsvg')
max_yr <- 4 # maximum number of years farmland grass can grow before it is 
## killed (should be <8)
## Do your multi-year farmland grass schedules consider the type of the 
## following crop (summer or winter crop)? (e.g., a '_1.5yr' schedule with a 
## kill op in spring allows for planting a summer crop immediately afterwards)
## If yes, you must define your summer crops
crop_s <- c('corn','csil','soyb')
## Do your summer crop schedules usually start with an operation in autumn 
## (e.g. tillage)? To combine them with farmland grass, it is necessary that you 
## provide 'half-year-schedules' ('half-year-schedules' are additional summer 
## crop schedules without operations in autumn) The adapted schedules should be 
## added to the crop management table with suffix '_0.5yr' (e.g. 'csil_0.5yr')
## If additional 'half-year-schedules' are not needed, because your normal 
## summer crop schedules do not start in autumn, type 'n'
additional_h_yr_sch_existing <- 'n' # 'y' (yes), 'n' (no)

##------------------------------------------------------------------------------
## SWATfarmR scheduling settings (step 16)
##------------------------------------------------------------------------------

## Number of CPU cores used to schedule the management operations of the HRUs.
## 1  = original serial SWATfarmR scheduling (one HRU after another).
## >1 = HRUs are split over this many parallel R worker processes
##      (Libraries/farmR_parallel_schedule.R). The value is capped at the number
##      of available cores minus 1. Each worker keeps its own copy of the
##      weather data in memory, so lower this value if RAM runs short.
farmr_n_cores <- 1

## Random seed for scheduling. Operation dates are random draws weighted by the
## weather conditions; with a seed the result is reproducible for the same
## inputs and the same number of cores. NULL = different result on every run.
farmr_seed <- NULL

## Optional calibration file to install in the finished setup (step 21).
calibration_file <- NULL
