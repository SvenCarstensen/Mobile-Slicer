# Desktop workflow comparison and validation history

**Architecture update.** iPad and Android support on-device slicing and optional [self-hosted processing](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md). Both now use a shared Bambu LAN client. Bambu account sign-in, linked-printer status, and cloud history were removed on both platforms. The independent iPad client provisions printer certificates on first use, and community builds include them. Plugin and account references in the dated validation sections below describe earlier builds. [Printer networking](printer-networking.md).

The current engine is **OrcaSlicer 2.5.4** at commit `74449c73`. The comparison below is the historical Bambu-based baseline, as of December 4, 2026. The baseline is the bundled desktop source at `cf1945fdbcd4b12545b6c32d6d1bc220a032834e` (02.09.02.62), not an unchecked later release. The iPad app still **does not have complete desktop feature parity**.

The comparison examined actual menus and implementations in `Vendor/BambuStudio/src/slic3r/GUI/GUI_Factories.cpp`, `Plater.cpp`, `Gizmos/`, `GLCanvas3D.cpp`, `Calibration*`, `AMS*`, `MultiMachine*`, `libslic3r/Model`, `Slicing`, `Preset`, and the iPad bridges in `Core/`. A settings field or printer preset alone is not evidence of a complete workflow or hardware approval.

## Historical cloud print removal — December 5, 2026

Build 0.4.0 (7) removes Bambu Cloud upload/start, certificate installation, signing-key import/storage APIs and the app-owned native print/signing implementation. Build 7 retained cloud account status and history alongside LAN printing. That build removed legacy signing and pending-job Keychain entries on launch while retaining the account session. Its tests replaced the retired signing and dispatch suite with native rejection of the old operations, absence of cloud-print UI, and credential-migration checks.

Validation for this change: 73 Flutter unit/widget tests and static analysis pass; eight focused iPad Simulator integration tests pass (removed native operations, LAN MQTT/FTPS/start, camera streams, account Keychain, screenshot workflow), with interactive account login deliberately skipped. A native XCTest verifies that cleanup is idempotent and preserves the account session while deleting only legacy signing/job records. Simulator and device networking libraries rebuild without cloud-print/signing objects. No physical printer or production account was used.

## OrcaSlicer 2.5.4 release candidate — December 17, 2026

Mobile Slicer 0.4.2 (14) builds the C++ engine from upstream commit `74449c731fb5ebcbb13dd950aa2016feef83a76c`. The 1,209 machine and 3,313 process identifiers remain available. Fifty-three new filament profiles bring the total to 8,005. Verify changed profile defaults when updating. The bridge and the profile importer both take the OrcaSlicer version from the pinned source.

The iPadOS simulator and Android tablet emulator each passed 1,268 integration tests. Both generated toolpaths for every machine profile. Two tests cover the Snapmaker U1 settings dialogs and verify that separate nozzle temperatures survive a 3MF round trip and reach the G-code heater commands. A separate regression exercises a 20 mm cube with chamber control enabled and disabled on a synthetic printer configuration. The output follows the printer capability even if the filament requests heating. The live sign-in check was skipped. No hardware commands were issued.

## Orca migration validation — December 5, 2026 (build 6 baseline)

Build 6 used the pinned OrcaSlicer 2.5.3 source. All 1,201 registered upstream printer/nozzle presets are included, plus eight H3C/P3C presets from the retained Bambu source. The catalog has 3,313 process and 7,952 filament presets, loaded by manufacturer. A searchable selector replaces the short Bambu-only list. Bed geometry and physical G-code origins follow each machine profile; non-Bambu machines export G-code, while Bambu profiles retain package creation and Open Bamboo Networking.

- 79 Flutter unit/widget tests pass; static analysis passes.
- Native catalog validation loads all 1,209 machine defaults and slices an actual model with each. This checks generation, not a physical print or every material/process combination.
- Existing native geometry, automatic orientation, painting, modifier, cut, connector, transform, adaptive-height, multi-material, project, preview and device tests were rerun against Orca. Tilted models with an empty first layer correctly fail with the object's native explanation and pass after suitable supports are enabled. Variable-layer tests use normal supports because Orca disallows Organic supports with variable layers.
- Seven generated Bambu packages (P1S, P2S, X1C, H2D, H3C, A1, A1 mini) pass archive integrity, metadata parsing and firmware G-code checksum checks. Orca filament IDs are translated using the pinned upstream Bambu mapping when generating Bambu G-code.
- MQTT/TLS, FTPS, controls, AMS drying and MJPEG/RTSPS camera tests use local peers or telemetry fixtures. Keychain and test signing validation pass. The separate cloud protocol/crypto suite passes 130 checks. Official browser login is deliberately skipped in unattended tests.
- All 19 native UIKit/Metal tests pass, including the new polygon mesh/grid/hit-test check for round and concave beds and the existing touch/Pencil handles.
- Fresh simulator screenshots show the new name, Orca accent and toolbar assets, normal and round beds, cutting and the layer range preview.

The source importer records all default-reference, plate-selection and extrusion-reset adjustments in `app/assets/profiles/sources.json`. Additional upstream `config.validate()` diagnostics are collected by the catalog test in `orca-profile-warnings.json` in the test app's Documents directory; calibrated manufacturer values are not silently clamped to generic schema ranges. Per-print Orca validation remains active. All testing here is automated or simulator based; hardware, real firmware, print fits and production cloud services remain unvalidated.

## Implemented desktop workflows

| Feature | iPad behavior | Validation coverage |
| --- | --- | --- |
| Arbitrary multi-selection | Multi-select toggles models/list entries; shared handles remain available | Widget viewport callbacks; separate native handle tests |
| Copy/cut/paste | App-internal clipboard across plates/projects; independent IDs and one undo step; preserves transforms, materials, object settings | Mirrored/rotated groups, overrides, height ranges, undo/redo |
| Align/distribute | Minimum edge, center, maximum edge on X/Y/Z; equal gaps for at least three objects, outer objects fixed | Transformed world bounds, spacing, unaffected objects |
| Center/fit/units | Center group, uniformly fit usable build volume, convert inches/mm, move selection between plates; rejects exclusion-zone collisions | Build volume, bed contact, reversibility, undo |
| Desktop printer presets | Local JSON and `.orca_printer` import on a compatible catalog machine and nozzle, reviewed machine overrides, separate saved copies | Synthetic Klipper start and end G-code verified after reload on an Android emulator and an iPad simulator using Docker |
| User process/filament presets | Effective values through native configuration; atomic local storage, selection, deletion, JSON library import/export; one filament slot per preset | Persistence, native types, two filament slots, invalid-import protection |
| Slice all plates | Sequential nonempty plates; separate real G-code, print 3MF, and preview per plate; navigation preserves results; edits invalidate mappings | Two native slices, empty plates, navigation, edits, cancellation between plates |
| Export multiple packages | iPad share sheet with individual packages | Package files checked; the user chooses the external destination |
| Adaptive layers | Original Bambu algorithm with quality/speed and smoothing; curve display/reset, iPad 3MF persistence, native slicing | Sphere, actual variable G-code Z spacing, 3MF round trip |
| Simplification | Original quadric edge collapse with triangle target; sliceable result; undo restores geometry and layer profile | Native reduction followed by slicing |

Clipboard exchange is app-local. The app's process and filament library uses its own JSON format. Desktop printer import reads only machine presets from a bundle. Adaptive curves replace numeric ranges and are invalidated by rotation, scaling, geometry changes, or printer changes. Simplification bakes the visible transformations into new geometry.

## Remaining differences

| Desktop area | Existing iPad implementation | Missing or limited |
| --- | --- | --- |
| Workspace | Individual/group transforms, mirror X, selection, plates, arrange/orient, object list | Face selection for lay-flat, marquee selection, automatic plate filling, full desktop packing, linked instances, full assembly hierarchy |
| Model structure | Editable parts, negative volumes, parameter modifiers, support enforcers/blockers; individual/group transforms, duplication, 3MF persistence | One hierarchy level; primitive-based volumes; imported modifier meshes and desktop 3MF volume import missing |
| Painting | Brush, Smart Fill by edge angle, Paint Bucket by connected value and Height Range by facet center. Touch/Pencil, eraser, undo, native annotations and Bambu 3MF output | Existing triangles only. Adaptive subdivision, contour brush and texture painting remain open |
| Cuts/geometry | Interactive XYZ plane handles and X/Y tilt rings, numeric values, closed cut surfaces, half selection, lay-flat, dowels/sockets, through dovetail and clearances, simplification | No assembly-volume cuts; up to 16 dowels or one movable/rotatable through dovetail, not multiple short dovetail connectors; topology changes reset painting/height profiles (undo restores); no surface smoothing, measurement, brim ears, surface text |
| Files/projects | STL and native 3MF/STEP/OBJ/AMF/SVG readers; iPad project metadata inside 3MF | Desktop 3MF partially flattened: instances can merge, painting/modifiers/assets missing; custom plate mapping not fully understood by desktop; more STEP/OBJ/AMF coverage needed |
| Presets | System catalog, native settings, local process/filament presets, desktop printer JSON and `.orca_printer` imports with matching base and nozzle | New machine definitions, desktop process and filament bundle import, comparison, account sync, automatic physical AMS/nozzle inventory matching |
| Materials/nozzles | Up to 16 project filaments, material changes, AMS sources in print dialog, manual or automatic Snapmaker U1 material and color reads by physical head | Complete physical extruder/nozzle mapping, automatic flushing-volume calculation, rack/laser/cutter workflows |
| Slicing | Original core, multiple plates, supports, object/process settings, variable/adaptive layers | Manual painting/smoothing of the height curve, finer background scheduling, desktop multiplate packages; 2,097,150 project triangles and 100 MiB per input file |
| Preview | Actual paths, inclusive two-handle layer range, line/material/speed colors, rotatable 3D lines, plate selection, validated layer pauses and manual color changes for compatible profiles | Volumetric extrusion, complete legends/filters, individual path segments, automatic tool switches at a chosen layer, detailed material/cost breakdown |
| LAN devices | Dart MQTT/TLS live status, layers, HMS and printer details, manual firmware refresh, temperature/fan/light/speed, pause/resume/cancel, FTPS listing and plain `.gcode` upload, and AMS controls | Start newly uploaded jobs on the printer. Physical validation is pending. Standard filament controls use supported AMS unit/tray addresses. Drying depends on model and firmware permission. General file download and deletion, firmware updates, and automatic discovery are outside this workflow |
| Camera | LAN MJPEG/RTSPS, full screen, diagnostics, printer recording and time-lapse commands, and manual FTPS listing and sharing of supported MP4/AVI clips | Requires firmware and storage support. Hardware and storage validation pending. Cloud live view and tablet-side recording are outside this workflow |
| Calibration | Dimensional cube, internal bed/vibration/noise commands | Flow/pressure-advance test series, evaluation, per-material persistence, device-specific assistants |
| Bambu account and MakerWorld | Local printer telemetry via LAN | Bambu Cloud sign-in, cloud print history, remote camera, MakerWorld, account presets/projects, and fleet management are outside the current app |
| Android | Reusable Dart domain and Flutter UI | Android NDK, GPU and camera adapters, Keystore-backed settings storage, sharing, and device tests |

Local model/project/preview/calibration work does not depend on the partnership reply. Each remaining area needs real data models, native integrations, and tests; disabled menu items would not establish feature parity.

## Implementation details

### Painting, volumes, and device extensions

Introduced December 3, 2026. **Paint model**, **Add / edit volume**, and **Advanced cut / connectors** are in Prepare → Model tools. A stroke paints one part; two fingers move the view. Four painting annotations pass through original `TriangleSelector` into native `FacetsAnnotation`, including standard Bambu 3MF data, not only `Metadata/ipad-studio.json`.

Volumes appear under their parent, remain independently transformable, and move/copy with the parent. Parameter modifiers provide local infill/walls and other valid object overrides. Negative volumes may extend outside a part. STL export rejects projects with volumes and recommends 3MF to avoid losing cutouts. Lossless re-import is for iPad-native projects; standard desktop 3MF remains limited.

AMS changes require a confirmed target temperature and optional extruder. Active printing blocks load/unload, RFID reread, and reader settings. The app displays the reported active AMS tray or external spool and blocks controls when firmware reports a requirement for vendor-signed commands. Device responses are shown separately from “sent”. Recording and timelapse store on the printer. Physical printer, AMS, and camera checks remain pending.

Tests include `app/test/model_editing_test.dart`, `app/integration_test/model_editing_test.dart`, and native brush tests in `app/ios/RunnerTests/RunnerTests.swift`. Integration checks read saved projects with the original Bambu 3MF reader without the iPad extension, inspect actual sliced filament changes/local infill/holes/cut parts, and generate network commands without connecting to a printer.

### AMS drying and dovetails

Device → **AMS drying** shows detected units, temperature, relative humidity, minutes remaining, phase, and blocking reasons. Start sends `ams_filament_drying` mode 1 for 1–72 hours; stop uses mode 0. Pinned desktop limits are AMS 2 Pro 45–65 °C and AMS HT 45–85 °C. Users must choose settings compatible with all filaments and spools; no high material temperature is chosen automatically.

At send time the native bridge checks `print.fun2` bit 5, AMS type/phase from `info`, and `dry_sf_reason`. Old AMS/AMS lite and unknown types cannot start drying. Power/filament blocks are displayed and respected; `close_power_conflict` and `rotate_tray` remain false. Start requires an idle printer; stop can remain available during printing. Telemetry determines success: the UI does not optimistically claim “Drying” on send. Humidity-controlled programs, spool rotation, and rack/multizone dryers are absent. Sources: `DevDryer.cpp`, `DevFilaSystem.cpp`, `AMSDryControl.cpp`, OBN `research/12.07-ams-filament.md`.

The dovetail exposes narrow width, full joint height, flank angle, direction, position, width clearance, and depth clearance. Both halves are kept and slide together sideways. Original `Cut::perform_with_groove` operates in joint-local coordinates. Welding at 0.00001 mm and native union remove internal faces before transforming back. Invalid, oversized, or out-of-area joints fail without project changes; undo restores the entire operation. Physical fit depends on printer/material and is untested.

`app/test/ams_drying_test.dart` and `app/integration_test/drying_dovetail_test.dart` use simulated telemetry and real native command generation without MQTT. Geometry cases cover straight/tilted cuts, closed meshes, clearance volume loss, undo, and slicing.

### Interactive plane and connector handles

Cut mode accepts one printable parent without volumes. XYZ arrows translate and X/Y rings tilt; targets are at least 44 points with offset camera-facing alternatives. Yellow plane/intersection, blue/orange halves, and connector wire outlines update during gestures. Material removal and clearances are computed only by the actual cut. Numeric options update the same draft. Plane positions use bed coordinates; connector positions use its local basis. Reset restores the centered horizontal plane while preserving connector options.

Handles modify no mesh buffers. Cut commits one project undo step; Cancel/Escape discards the draft. Selection, plate/tab, and geometry changes exit cut mode. Camera, zoom, resizing, and backgrounding cancel active gestures while preserving the last committed draft. Scene revision and draft version reject stale callbacks. Bounds checks disable cutting before native geometry validation.

Connector mode provides numbered free-drag markers, U/V axis handles, and an orange dovetail rotation handle. Near edge-on planes restrict free drag to the visible direction while offset axis handles expose both axes. Up to 16 dowels support individual selection/add/remove, with at least one retained. Numeric options edit the selected position only; diameter/depth/clearance are shared. One through dovetail supports position and direction. Handles and native cuts share the explicit basis even on tilted/downward planes. Preview commits to the draft on release, never to the model. Overlapping dowels/out-of-bounds holes are rejected early; sufficient material through both insertion depths is checked by the native cut.

The Flutter data/platform-channel contract is reusable for Android; the current native handles/preview use UIKit and Metal.

### Rotatable preview and layer interval

Preview starts in 3D. A finger/Pencil drag rotates the bed and paths; pinch zooms. Top view pans; 3D restores rotation. Reset restores initial perspective/zoom and preserves the layer range. Layers, travel moves, and colors are independent of the camera.

The lower handle selects the first visible layer and the upper the last, both inclusive. Slicing, G-code import, and changing plate previews select the full range. Joined handles show exactly one layer and can separate again. A one-layer result disables the slider but remains visible. The previous “Up to layer” switch is removed; selected layers use full color, and layers outside the interval are hidden. Layer/Z ranges are displayed. These operations do not change models or print files.

## Validation history

### Layer events, region painting and U1 filament sync

The independent app ran on 11-inch and 13-inch iPad Pro M5 simulators with iPadOS 27 and a disposable Linux ARM64 Docker server. An Android 17 ARM64 tablet emulator used the local engine and repeated the layer event test against Docker. The three feature tests ran on all three devices. The larger mesh and live printer checks used the 11-inch simulator and Android emulator.

- **Preview** added a pause before the third printed layer of a Bambu A1 job. The test read the embedded G-code from the print package and compared it with the standalone file. A stock U1 profile generated a manual change. An imported Klipper preset generated a pause. Changing the layer height so the event no longer matched prevented export.
- **Painting** tested Smart Fill, Paint Bucket, Height Range, erasing, undo, reopening a project, native 3MF annotations and two-filament slicing. On both platforms, Smart Fill selected 168,200 triangles on one side of a 20 mm cube with 1,009,200 triangles. The full model was sliced and the annotation survived a 3MF round trip.
- **U1** tests used a local Moonraker fixture to vary materials, remap heads, leave a head empty and delay or truncate replies. A separate read-only check on both platforms matched four loaded PLA colors to their physical heads on a real Snapmaker U1. No file was sent and no physical print was started.

The tablet tests used simulated devices. Physical stylus input, printer execution of the generated pauses and color changes, heating and printed fit remain unverified.

### Earlier snapshots

These entries describe the checks run for each snapshot. Device installation requires signing.

| Snapshot | Automated/build evidence | Manual simulator evidence |
| --- | --- | --- |
| Painting and initial device work | 12 native gesture tests; earlier 10 desktop/material/transform/orientation integrations; simulator/device native libraries and unsigned release builds | Normal app launched on 11- and 13-inch M5 simulators, iPadOS 27; visible red support-blocking brush stroke and parameter modifier creation on 13-inch |
| AMS drying / dovetail | Analyze clean; 60 unit/widget tests; 4 new drying/dovetail integrations plus 4 model/AMS/camera integrations; native simulator/device libraries, normal simulator build, unsigned release | 20 mm cube cut with dovetail and lay-flat, arranged, sliced to 60 layers; scrolled flank-angle/direction/depth-clearance dialog; logs `Build/validation/ams-dovetail/` |
| Interactive plane, December 3 | Analyze clean; 65 unit/widget tests, 15 native tests, one new plane/dovetail/slice/undo integration; simulator debug and unsigned device release | Z moved 10.00→13.60 mm; outside plane disabled Cut; X tilt −41.427° checked numerically; two laid-flat/arranged parts sliced to 83 layers; logs `Build/validation/cut-plane/` |
| Interactive connectors, December 4 | Analyze clean; 70 unit/widget tests, 18 native tests, 3 new connector integrations plus 5 model/plane integrations; native simulator/device, simulator debug, unsigned device release | U handle 4.466 mm, free drag to U −4.338/V −0.783 mm; second dowel moved independently, original reselected; two halves/two dowels and undo. Dovetail U 1.252/V 1.434 mm, direction 8.870°, two halves laid flat/arranged and sliced to 60 layers; logs `Build/validation/cut-connectors/` |
| Rotatable preview, December 4 | Analyze clean; 73 unit/widget tests; simulator build | 100-layer cube starts in 3D; direct drag rotates bed/paths; layer 100→55; reset restores view and keeps layer 55; logs `Build/validation/preview-rotation/` |
| Inclusive layer range, December 4 | Analyze clean; 75 unit/widget tests; simulator debug; five focused preview tests rerun | 100-layer cube reduced to layers 29–71, then restored to 1–100 with full model; logs `Build/validation/layer-range/` |

Plane tests cover portrait/landscape, stale gestures, cancellation, validation, unchanged mesh/undo during previews, native translation/tilt/offset handles, single commit, scene/background changes, and touch/stylus input routing. Connector tests inspect actual holes on oblique planes, translated/rotated dovetails, closed meshes, slicing, undo, atomic rejection, independent selection, and unchanged geometry buffers; the toolbar is covered in both 11-inch orientations. Preview tests use actual Flutter touch/stylus gestures and rendered pixels to check rotation, pinch, both inclusive bounds, merged/separated handles, and the disabled single-layer case.

## English interface and documentation

The December 4 English update translates app-owned Flutter UI, accessibility labels, permission descriptions, native Swift/C++ errors, and all project documentation. English is recorded as the ongoing project language in `AGENTS.md`. User content, upstream preset names, protocol identifiers, third-party sources, and license texts are preserved. The simulator capture harness suppresses secure-storage reads without deleting or changing existing credentials.

Validation: `flutter analyze` reported no issues; 75 unit/widget tests, the documentation simulator integration, and the normal simulator debug build passed. Native simulator libraries were rebuilt. The December 4 captures documented Prepare, interactive connectors, full 3D preview, and an inclusive layer interval. The system status-bar date uses the simulator system language.

## Reproduction

Follow the [validation instructions](../README.md#validation). Run `integration_test/orca_regression_test.dart` on a fresh local-capable iPad simulator to use the bundled engine. To run it against Docker, start an isolated service and supply the test connection parameters. That suite includes the geometry, cutting, model editing and drying tests. The Android regression suite uses local slicing. The dedicated remote suite runs on both platforms. Device tests simulate telemetry and use local endpoints.

Documentation screenshots use `app/integration_test/documentation_screenshots_test.dart` with `--dart-define=CAPTURE_NATIVE=true` and `scripts/capture_simulator.py`. They capture the actual simulator compositor, including the native Metal view, and use only a local demonstration model. The capture workflow does not connect to a printer.
