# Validation record

## Version 1.4.0-swat62 (2026-12-31)

- Default executable: SWAT+ 62.0.0 CREATE build 5, SHA-256 `36033A60...`, identical to
  the asset of release v62.0.0-create.5 and to its `BUILD_INFO.txt`.
- The public 314-HRU example completed Step 1 with the standard settings. 252 of its 257
  input files are the same as in 1.3.0. The others differ as intended: `cal_parms.cal`, the
  deposition files, and the management dates, which SWATfarmR draws at random here.
- `hlife_n` = 100 days in `calibration.cal` changes the aquifer NO3 with the new
  `cal_parms.cal` and has no effect with the old one.
- Two larger models (9,967 and 10,397 routing units) ran in full with builds 4 and 5
  without NaN. Flow, sediment and NO3 are the same, dissolved P at the outlet is higher
  (see `CREATE.md` of the executable).
- **Step 1 is not exactly repeatable.** WhiteboxTools `BreachDepressionsLeastCost` gives a
  slightly different DEM in every run when it uses several processors. Two builds of one
  model differed in the connections of 478 of 9,967 routing units; KGE and PBIAS at two
  gauges were the same within 0.01 and 0.2 points. Share the finished
  `clean_setup` when results have to be identical.
- Not tested: a calibrated model, and the new parameters in a hard calibration.

## Version 1.3.0-swat62 (2026-12-30)

- Default executable: SWAT+ 62.0.0 CREATE build 4, SHA-256 `FEDF08B0...`, identical to
  the asset of release v62.0.0-create.4 and to its `BUILD_INFO.txt`.
- The public 314-HRU example completed Step 1 with the standard settings and online
  deposition disabled, without NaN in the channel, reservoir and water balance tables.
  Channel, reservoir and point source files are the same as in 1.2.0. At the outlet,
  2005-2023, flow changed from 0.2246 to 0.2248 m3/s, sediment by -0.2% and NO3 by +0.5%.
- The loads of exco point sources in the channels were compared with the input on this
  example and on two other models (see `CREATE.md` of the executable). The example's own
  point sources have zero loads.
- Not tested: the new sediment outflow of reservoirs and wetlands on a calibrated model.

## Version 1.2.1-swat62 (2026-12-30)

- The bundle verifier passed with SWATprepR 1.0.18. Its new tests of the point source
  channels fail with 1.0.17 and pass with 1.0.18, together with the existing tests.
- Step 10 wrote the same point source files for the public example as in 1.2.0. No other
  step and no model code changed, so the full setup was not repeated.

## Version 1.2.0-swat62 (2026-12-30)

- Default executable: SWAT+ 62.0.0 CREATE build 3, SHA-256 `D1C4D902...`, identical
  to the asset of release v62.0.0-create.3 and to its `BUILD_INFO.txt`.
- The public 314-HRU example completed Step 1 with the standard settings, from
  SWATbuildR to `clean_setup`, with online deposition disabled. The model run ended
  with "Execution successfully completed" and without NaN in the channel and basin
  water balance tables. The SWATrunR integration test and a SWATdoctR verification
  run with a given simulation period used the same setup.
- Channel code on the connection tables of two larger SWATbuildR projects:

| | Catchment A (10 m DEM) | Catchment B |
|---|---|---|
| Area, channels | 3,818 km2, 95 | 676 km2, 151 |
| Drainage area of the largest channel, 1.1.0 -> 1.2.0 | 43 -> 2,639 km2 | 1.4 -> 564 km2 |
| Width of that channel | 10.1 -> 43.2 m | 3.1 -> 25.1 m |
| Depth of that channel | 0.67 -> 1.61 m | 0.32 -> 1.16 m |
| Channels with slope < 1e-4, all corrected | 7 | 40 (29 at the lower limit 1e-4) |
| Slopes changed on other channels | 0 | 0 |

  Areas are smaller than the catchment because land that drains to closed depressions
  or lakes without an outlet is not counted. Catchment B has reservoirs linked in
  both directions, which stopped the first version of the drainage area routine;
  one of the two links is now ignored, by the rule of step 5b.
- SWAT+ was not run and no calibration was repeated for these two catchments.
- `_tools/test_channel_geometry.R` covers the equations, drainage area, slope and the
  executable check. The package suites of SWATprepR 1.0.17, SWATdoctR 0.1.34 and
  SWATtunR 0.3.16 passed.

## Version 1.1.0-swat62 (2026-11-30)

- The Windows bundle verifier checked R 4.5.1, 274 installed packages, seven
  SWAT package pins, eight projects, archive and executable checksums, the
  plant schema, and the atmospheric deposition modes.
- Package suites passed 119 expectations across SWATreadR 0.1.0.9016,
  SWATdoctR 0.1.33, and SWATfarmR 4.0.6. They covered selected-HRU reads and
  skipped-operation records in in-memory and SQLite scheduling projects.
- The public 314-HRU example completed Step 1 with the standard settings.
  A second run exercised the optional raster calculations, two-worker
  management scheduling, and direct aquifer-to-channel routing. Both runs
  used the bundled Intel executable and disabled online deposition.
- Step 2 generated its report with selected daily plant-weather rows. The
  harvest plots excluded crops flagged by the existing plotting rules.
  The SWATrunR integration test also returned outputs from the public model.
- Focused fixtures covered channel migration and idempotence, reservoir and
  sink connections, zonal aquifers, and rotations that wrap across simulation
  years. A 205-object loop-check fixture produced the same result with one
  and two workers.

These checks cover execution and input/output behavior on the public reference
model and synthetic fixtures.

## Release 1.0.7-swat62: 2026-10-07

The public bundle's environment verifier passed with portable R 4.5.1,
274 installed packages, seven SWAT packages, eight workflow projects,
archive and executable SHA-256 checks, and the revision 62 reference plant
schema. All 61 workflow scripts parsed, all 36 detected dependency packages
loaded, and the atmospheric-deposition routing regression tests passed.

All seven package source-test suites passed: 148 expectations, with no
failures, errors, or warnings. `R CMD check --no-manual --no-build-vignettes`
passed for SWATreadR 0.1.0.9015, SWATdoctR 0.1.32, and SWATrunR 1.1.0.9020.
The first two packages reported no notes. SWATrunR reported two existing
notes concerning static code analysis and an unused import; it reported no
errors or warnings. These checks used synthetic fixtures and did not run
a catchment simulation.

The outgoing software changes were checked against an explicit file
allowlist, private model-input fingerprints, private identifiers, and
common secret signatures. No working-model files, generated outputs, or
private validation records were included. Package archives were built
from the source commits recorded in `config/package-manifest.csv`.

## Historical validation: release 1.0.6-swat62

Validation date: 2026-09-05
Bundle version: 1.0.6-swat62
Platform: Windows 64-bit

## Environment verification

`verify_bundle.bat` verified:

- portable R 4.5.1;
- RStudio 2026.05.0+218;
- 274 packages recorded in the private library manifest;
- all seven SWAT package versions and loadable namespaces;
- all seven package source-test directories, with 102 focused expectations;
- all eight RStudio project paths;
- all statically detected workflow dependencies and the absence of run-time package installers;
- atmospheric-deposition routing for disabled, catchment CSV, and EMEP NetCDF modes;
- online EMEP as the default when no atmospheric-deposition environment variables are set;
- SHA-256 checksums for the seven package archives and three primary executables;
- PE executable headers and the absence of unresolved executable/DLL Git LFS pointers.
- the revision 62 `plants.plt` schema and all 268 supplied custom/calibrated plant rows.
- staging exactly one tested Intel revision 62 executable in a generated `clean_setup`.
- repository-relative active workflow paths and ignore rules for generated verification, calibration, and scenario outputs.

Result:

```text
OK: R 4.5.1; 274 pinned library packages; 7 SWAT packages; 8 workflow projects; staged executable; revision 62 plant schema; SWAT+ revision 62.
[SUCCESS] The portable SWAT+ revision 62 bundle is complete and internally consistent.
```

The deposition regression test also reports:

```text
OK: atmospheric deposition none, file, and emep modes are routed correctly.
```

A separate integration check used the supplied catchment's historical deposition
CSV as a temporary external fixture. The workflow called the real SWATprepR
`add_atmo_dep()` function, wrote `atmodep.cli` in a copied model, and the pinned
Intel revision 62 executable completed that model successfully. The temporary
fixture is not included in this reusable repository.

An online EMEP integration check opened all 20 official 2025 Reporting OPeNDAP
files for 2004-2023 and extracted finite catchment values. The workflow wrote
`atmodep.cli`, and the Intel revision 62 executable completed the resulting
model. This verifies both current filename forms (`_rep2025.nc` through 2022
and the unsuffixed 2023 file).

## SWAT+ executable run

The bundled `bin/swatplus-62-ifo-win_amd64-Rel.exe` was run against a copied revision 62 reference setup. The simulation covered 2004 through 2023 and exited with code 0.

Result:

```text
SWAT+ Revision 62
Intel (2021.6.0.20220226), 2026-06-15 21:12:38, Windows
Execution successfully completed
```

The run wrote the requested SWAT+ result files, including `simulation.out`, `hydin_yr.txt`, `hydout_yr.txt`, and `hru_wb_yr.txt`.

The original 53-column `plants.plt` produced unresolved-plant diagnostics for
`csil`, `fesc_mgt`, `lupn`, `oats`, `rnge`, `rye`, and `trit`, which caused the
engine to report `agrc`. After adding the three revision 62 lignin fields, the
same 2004–2023 model completed with no unresolved plant diagnostics and
`mgt_out.txt` retained the intended crop names. SWATdoctR now rejects any run
that contains this diagnostic instead of generating a misleading PDF.
SWATdoctR 0.1.31 also removes its temporary run on success or error and removes
the `.run_verify` parent when it is empty. Its focused cleanup test retains the
parent only when another run is present.

A fresh 2004 management-output verification ran the installed package against
the active `1_Setup/Temp/clean_setup`, returned 1,105 management rows, and left
no `.run_verify` directory. That clean setup contains exactly one executable,
whose checksum matches the bundled Intel revision 62 binary.

## SWATrunR integration run

The same reference setup was run through the bundled SWATrunR 1.1.0.9019 package with `_tools/test_swat_run.R`. SWATrunR resolved the executable through `SWATPLUS_EXE`, completed the simulation, parsed `basin_wb_aa`, and returned two result objects.

```text
OK: SWATrunR used the bundled SWAT+ revision 62 executable and returned 2 result object(s).
```

## Scope

This record verifies executable, package, and workflow compatibility for the supplied setup. Scientific calibration, validation thresholds, parameter transferability, and input-data suitability must be evaluated for each catchment.
