# Portable SWAT+ revision 62 workflow

[![DOI](https://zenodo.org/badge/DOI/10.5281/zenodo.23619138.svg)](https://doi.org/10.5281/zenodo.23619138)

Archived release 1.0.7-swat62: [10.5281/zenodo.23619139](https://doi.org/10.5281/zenodo.23619139).

**Project webpage:** [Explore the workflow, setup instructions, and pinned environment](https://mr-eini.github.io/SWATplus62-Portable-Workflow/).

This repository is the complete Windows workflow bundle for preparing, checking, running, calibrating, validating, and evaluating SWAT+ models with the updated SWAT R packages. It preserves the original module structure and the familiar `st*_run.bat` launchers.

The bundle is isolated from packages installed elsewhere on the computer. Every launcher uses the included R 4.5.1 runtime and the included `renv/library`; it refuses to open a module if one of the seven SWAT packages has the wrong version or resolves outside that library.

## Version 1.4.0-swat62

The default executable is SWAT+ 62.0.0 CREATE build 5
([v62.0.0-create.5](https://github.com/MR-Eini/swatplus-62-create/releases/tag/v62.0.0-create.5)).

- **Dissolved P from tile drains** now leaves with the drain water instead of with
  surface runoff. Check P calibrations of models with tile drains again.
- `lat_orgn` and `lat_orgp` were 100 times too small. No effect while they are 0.
- **New calibration parameters**, off unless you use them: `tile_orgn` and `tile_orgp`
  (organic N and P in drain water, mg/l) and `wet_nsolr`, `wet_nsetlr`, `wet_solnstl`
  (nitrogen settling in wetlands). See section 5 of `_Workflow/4_RiverDischarge/README.md`.
- **`cal_parms.cal` corrected.** `hlife_n` and `no3_init` were ignored in
  `calibration.cal` because the file stated two parameters too few, and the limits of
  `nsetlr1/2` and `psetlr1/2` were far above the values the model uses. Copy the file
  into the `TxtInOut` folder of existing models.
- **One setup script for every project.** Coordinate systems of weather stations and
  point sources (`weather_epsg`, `pnt_epsg`) and the largest distance of a point source
  to a channel (`pnt_max_dist`) are set in `settings.R`. Point sources are assigned to the
  nearest channel line.

## Version 1.3.0-swat62

The default executable was SWAT+ 62.0.0 CREATE build 4
([v62.0.0-create.4](https://github.com/MR-Eini/swatplus-62-create/releases/tag/v62.0.0-create.4)).

- **Point sources now carry their load.** Before you run a model, check the units
  (sediment in **t/day**), the coordinates and the receiving channels in `exco.con`.
- Reservoirs have the area given in the input, and reservoirs and wetlands release
  sediment at every concentration. Results change in models with point sources,
  reservoirs or wetlands, so check the calibration again.
- The change of the sediment outflow has not been tested on a calibrated model yet.

## Version 1.2.1-swat62

SWATprepR 1.0.18 corrects the channels of point sources in `prepare_ps()`. They could be
wrong if a channel shapefile was used, if the stations were not in WGS84, or if stations
and data had a different order. Check `exco.con` or `recall.con` of existing models.

## Version 1.2.0-swat62

**Rebuild models made with 1.1.0 or earlier.** Their channels are far too small, so
flow, sediment and nutrient calibrations have to be checked again.

- **Channel size.** Width and depth were calculated from a number of DEM cells
  instead of an area in m2. The drainage area is now accumulated along the object
  connections (outlet of a 3,818 km2 test catchment: 10 m wide before, 43 m now).
  The equations can be replaced by regional ones in `settings.R`.
- **Channel parameters.** `hyd-sed-lte.cha` is written in the order in which revision
  62 reads it (sinuosity, critical velocity factor, bankfull flow factor).
- **Channel slope.** Channels flattened by filling and breaching the DEM
  (slope below 1e-4) get the slope of the original DEM.
- **Executable.** The default was SWAT+ 62.0.0 CREATE build 3
  ([v62.0.0-create.3](https://github.com/MR-Eini/swatplus-62-create/releases/tag/v62.0.0-create.3)).
  Its results differ from the official revision 62 executable, which stays in `bin`.
- **New defaults.** `aquifer_routing = 'con'`, `fix_sinks_to_aquifer = TRUE` and
  `closed_reservoirs_to_aquifer = TRUE`: no channel becomes NaN and no water leaves
  the model at objects without an outlet.
- **Packages.** SWATprepR 1.0.17 corrects the wilting point in `get_soil_parameters()`
  (soils prepared with older versions have a wrong available water capacity).
  SWATdoctR 0.1.34 writes the simulation dates to `print.prt`. SWATtunR 0.3.16
  updates links.

Point sources (`exco`) carry no load with this executable; corrected in 1.3.0.

## Version 1.1.0-swat62

Step 1 migrates revision 62 channel hydraulics and handles perennial crop
rotations across the end of the simulation period. It also supports optional
parallel scheduling and catchment-specific routing changes. The public example
uses its supplied reference inputs and starts with serial processing.

Step 2 reads only the selected HRUs into R for the daily plant-weather plot.
SWAT+ still writes the full daily report to the temporary run directory.
Use `hru_ids` with `read_swat_verification()` or the
`recover_saved_run.R` template to apply the same selection to retained runs.

## Start here

This repository uses Git LFS for Windows executables and DLL files. Clone it with Git LFS enabled:

```bat
git lfs install
git clone https://github.com/MR-Eini/SWATplus62-Portable-Workflow.git
cd SWATplus62-Portable-Workflow
verify_bundle.bat
```

After verification succeeds, double-click the launcher for the module you want:

| Launcher | Project |
|---|---|
| `st1_run.bat` | Setup and input preparation |
| `st2_run.bat` | SWATdoctR verification report |
| `st3_run.bat` | Crop-yield soft calibration |
| `st4_run.bat` | River-discharge hard calibration, validation, and verification |
| `st51_run.bat` | Status-quo farm management |
| `st52_run.bat` | Cover-crop farm management |
| `st53_run.bat` | Crop-rotation farm management |
| `st54_run.bat` | NBS scenario simulations and indicators |

Run `install_or_repair_packages.bat` if the package verification fails. It reinstalls the exact archives in `packages/` without updating dependencies or using the user library.

The setup stage puts exactly one tested Intel revision 62 executable in its generated `clean_setup`, so every later module can run the model from that folder. SWATdoctR removes each temporary verification run and the empty `.run_verify` parent after it returns. Set `keep_folder = TRUE` only when a run must be retained for debugging.

Generated simulation, backup, model-run, and verification-report folders are ignored by Git. Running the workflow therefore does not add those outputs to a future commit.

## Pinned environment

| Component | Pinned version |
|---|---|
| R | 4.5.1 |
| RStudio | 2026.05.0+218 |
| SWAT+ | 62.0.0 CREATE build 5, Intel Windows build (official revision 62 build also included) |
| SWATreadR | 0.1.0.9016 |
| SWATrunR | 1.1.0.9020 |
| SWATtunR | 0.3.16 |
| SWATdoctR | 0.1.34 |
| SWATfarmR | 4.0.6 |
| SWATprepR | 1.0.18 |
| SWATmeasR | 0.9.4 |

`config/package-manifest.csv` records each source repository, commit, archive, and SHA-256 checksum. `config/library-manifest.csv` records every installed dependency in the private library. `config/binary-manifest.csv` records the executable sizes and checksums.

The detailed test evidence is in [`VALIDATION.md`](VALIDATION.md). The cause and correction for revision 62 crop names becoming `agrc` are documented in [`PLANTS-SWAT62.md`](PLANTS-SWAT62.md). Maintainers can repeat the SWATrunR integration test with:

```bat
R-Portable\bin\x64\Rscript.exe --vanilla _tools\test_swat_run.R C:\path\to\swatplus\text\setup
```

## Atmospheric deposition input

No catchment-specific `atmo_dep.csv` is embedded. Atmospheric deposition defaults to online `emep` mode and uses the verified official EMEP 2025 Reporting source for 1990-2024. To disable deposition, set `SWAT_ATMO_DEP_MODE=none`. To use a prepared CSV, set `SWAT_ATMO_DEP_MODE=file` and provide `SWAT_ATMO_DEP_FILE`. `SWAT_ATMO_DEP_NETCDF` can override the online source for another reporting cycle.

The setup routes all three modes through `configure_atmo_dep()`. The function returns immediately for `none`; for `file` and `emep`, it obtains catchment data and calls `add_atmo_dep()` exactly once. `verify_bundle.bat` tests this control flow without downloading external data.

## Configure a different catchment

Set the input paths and simulation years in `_Workflow/1_Setup/settings.R`.
For large setups, `buildr_fast_rasters` enables raster-wide calculations,
`buildr_n_cores` controls loop-check workers, and `farmr_n_cores` controls
management scheduling workers. Each management worker uses its own weather
data in memory. Set `farmr_seed` to repeat the same scheduling configuration.

Step 1 also has settings for DEM depression filling, stream burning and zonal
aquifers (off by default), and for routing units and reservoirs without an outlet
(sent to the aquifer by default). These settings change the hydrological model and
should match the catchment's conceptual model. A compatible local revision 62 executable can be selected
with `swat_exe` or the `SWATPLUS_EXE` environment variable.

## Compatibility evidence and limit

The Intel SWAT+ revision 62 executable completed the supplied model and produced outputs. The updated workflow also produced SWATdoctR, calibration, validation, verification, farm-management, preparation, measurement, NBS-scenario, and indicator artifacts during compatibility testing.

The separate GNU revision 62 build stopped during weather initialization for this supplied model with a floating-point exception. This bundle therefore pins the verified Intel build. Successful execution establishes software compatibility; it does not by itself establish scientific calibration quality for another catchment.

## Folder layout

```text
SWATplus62-Portable-Workflow/
|-- R-Portable/             R 4.5.1 runtime
|-- RStudio-Portable/       RStudio 2026.05.0+218
|-- renv/library/           private, preinstalled R library
|-- packages/               exact SWAT package source archives
|-- bin/                    SWAT+ rev. 62, writer, WhiteboxTools
|-- _Workflow/              all workflow modules and input data
|-- config/                 package, library, and binary manifests
|-- _tools/                 shared verification and launch logic
`-- st*_run.bat             one launcher for each original module
```

Run this folder from a local Windows 10/11 64-bit drive. Keep the internal folder names unchanged.

The R packages, R, RStudio, SWAT+, WhiteboxTools, workflow data, and referenced datasets retain their respective licenses and terms.
