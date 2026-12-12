> **Independent, unofficial community project. This is not an official OrcaSlicer or Bambu Lab project and is not affiliated with or endorsed by either project or company.**

# Orca Slicer Mobile

A standalone slicer for **11-inch and 13-inch Apple Silicon iPads (iPadOS 18 or later)** and **64-bit ARM Android tablets (Android 8.0 / API 26 or later)**, with a Flutter interface and the original OrcaSlicer C++ slicing engine. Model processing and slicing run locally on the tablet; no running desktop application or slicing server is required.

The app will be **free**. Both the iPad and Android tablet platform integrations are implemented in this repository. The app interface and project documentation are in **English**, which is also the language for future documentation.

## Early development snapshot — testers wanted

**Development snapshot: 0.4.0.** This is an initial public development snapshot, not a finished product or a complete replacement for desktop OrcaSlicer. Validation so far uses automated tests, the iPad Simulator, and an `arm64-v8a` Android tablet emulator. Real iPads, physical Android tablets, Apple Pencil/Android styluses, and the different printer/firmware combinations need further testing.

**Interested in trying it? Contact mail@appcreation.de or register your interest in a [GitHub issue](https://github.com/SvenCarstensen/Orca-Slicer-Mobile/issues).** A closed TestFlight beta is being prepared in the **AppCreation GmbH** account. The new app record is created with bundle ID `de.appcreation.orcaslicermobile`; the icon update **0.4.0 (9)** is submitted for external Beta App Review, with verified status **Waiting for Review**. Build 9 is assigned to the closed external group and internal validation group. Build 8 was withdrawn from review and detached from both groups. The previous individual-account approval does not transfer. Invitations will be sent individually after approval and eligibility confirmation. **France remains excluded.** There is no public TestFlight link. Keep email addresses and other private information out of public issues. See [TestFlight preparation](docs/testflight.md), [App Store drafts](docs/app-store-release.md), and [privacy information](docs/privacy.md).

Please include your tablet model (iPad or Android tablet), OS version, printer model, and firmware. Feedback on interaction, import/export, slicing, multi-color printing, LAN/Wi-Fi connectivity, AMS, and camera behavior is welcome. Report bugs with reproducible steps and, where useful, a non-confidential model file. Please do not post invitation email addresses or credentials in public issues.

## Screenshots

### Multi-color 3MF Prepare, Preview, and Network Print (Android tablet)

Three captures of Orca Slicer Mobile 0.4.0 running on an Android tablet (`arm64-v8a`), showing desktop-style OrcaSlicer UI, multi-part/multi-color `.3mf` import (`T0`–`T3` on Snapmaker U1), native 4-color slicing with automatic Prime Tower placement, and direct network print confirmation.

#### Multi-color 3MF Prepare workspace

![Multi-color 4-part 3MF model prepared on Snapmaker U1 with 25-icon desktop toolbar and Filament grid](docs/images/07-android-multicolor-prepare.jpg)

#### Multi-color 3D toolpath preview and Prime Tower

![4-color 3D toolpath preview across 1,250 layers with automatically placed Prime Tower](docs/images/08-android-multicolor-preview.jpg)

#### Direct network Print dialog with toolhead assignment

![Start print confirmation dialog showing Octo/Klipper host and T0–T3 toolhead assignment](docs/images/09-android-network-print.jpg)

### Earlier iPad Simulator captures (December 5, 2026)

Six genuine captures of Orca Slicer Mobile 0.4.0 running in the **13-inch iPad Pro (M5) Simulator**, captured December 5, 2026. They demonstrate the implemented workflow, not physical printer or Apple Pencil validation. The device screen is intentionally disconnected. The system status bar follows the simulator's locale; the app interface is English.

#### Prepare and transform

![English Prepare workspace with model transform handles](docs/images/01-prepare.png)

#### Interactive cut plane and connectors

![Interactive cut plane and connector controls](docs/images/02-cut.png)

#### Full 3D toolpath preview

![Full model shown in the rotatable 3D toolpath preview](docs/images/03-preview.png)

#### Select a layer range

![Two slider handles select the visible layer range](docs/images/04-layer-range.png)

#### Printer connection

![English device interface with LAN connection controls](docs/images/05-device.png)

#### Orca printer profiles and round beds

![FLSun delta printer with its round bed in Orca Slicer Mobile](docs/images/06-delta-bed.png)

## Current capabilities

| Area | Implemented in this snapshot | Limits / remaining work |
| --- | --- | --- |
| Workspace | Desktop-style OrcaSlicer dark UI with Prepare, Preview, Device, Project, and Calibration tabs; 25-icon desktop Prepare toolbar; first-run and re-openable printer & nozzle setup wizard; side-by-side multi-plate 3D table view (add, switch, delete plates, move or drag objects between plates) on clean grid-free build plates with GPU-rendered planar plate action icons; top-bar **Print** button next to **Export** when a network printer is configured or connected; undo/redo; long-press plate menu; automatic arrangement/orientation; object labels | Not full desktop feature parity |
| Touch, Pencil, and stylus | Tap to select and drag to move; direct move, rotate, and scale handles for single or multiple selections; copy/paste, center, fit, align, distribute | Input paths checked automatically and on simulators/emulators; physical Pencil/stylus testing pending |
| Model editing | Primitives and extruded text; Boolean union, difference, intersection; simplification; splitting; adaptive layer heights; SVG/emboss text, measure, assemble/stack, brim ears, and texture displacement dialogs | No text on curved surfaces or manually painted layer height curve |
| Painting and volumes | Profile-gated multi-color filament painting (with live color swatches), support, seam, and fuzzy skin painting; editable parts, negative volumes, parameter modifiers, support enforcers/blockers | Paints existing triangles; no Smart Fill or adaptive brush subdivision |
| Cuts and connectors | Interactive tilted cut plane; touch/Pencil handles; up to 16 positionable dowels with sockets; one movable/rotatable through dovetail; numeric fit clearances | Parent objects without additional volumes only; cuts reset painting and layer profiles, with undo; printed fits not yet tested |
| Files and projects | STL import/export; content-aware readers for 3MF (including ZIP64, multi-part/multi-color desktop 3MF assemblies with per-part extruders, filament colors, and modifiers/negative/support volumes), STEP, OBJ, AMF, SVG; tablet 3MF preserves plates, transforms, presets, filaments, colors, painting, volumes, settings | STEP/OBJ/AMF need more test files. Desktop 3MF import does not yet import per-face brush painting or embedded project assets. Tablet plate mapping uses a custom 3MF extension |
| Presets, multi-color, and slicing | 1,209 printer/nozzle presets, 3,313 process presets, 7,952 filament presets: the pinned OrcaSlicer 2.5.3 catalog plus Bambu H3C/P3C additions; Orca-profile-driven multi-color printing for Bambu AMS, single-extruder MMU/CFS/ACE, dual-nozzle + AMS, and multi-toolhead/IDEX printers (desktop 2-column `Filament` grid, up to 16 physical/mixed filaments, custom filament colors, `+ Add Mixed Filament`, per-extruder/toolhead mapping, color-aware flushing volumes & prime tower, AMS tray auto-matching and sync); local user presets; native slicing of all plates; standard G-code for all printer families and Bambu `.gcode.3mf` for Bambu profiles | Preset availability is not physical compatibility validation. Physical printer validation across all toolchanger/AMS firmware combinations is still pending |
| Preview | Actual G-code moves across all plates; fluid 1-finger 3D rotation and toggleable top view; **two layer handles** with inclusive lower/upper bounds; colors by line type, actual filament color (auto-selected on multi-color plates with toolhead/filament legend), and speed; travel moves | Lines rather than volumetric extrusion tubes; additional desktop filters, pause/color-change editing, detailed costs missing |
| Network, Device, and AMS | Open Bamboo Networking MQTT/TLS for Bambu Lab LAN (status, temperatures, fans, lights, speed, pause/resume/cancel, FTPS upload/start, AMS mapping, load/unload, RFID, spool options); per-printer Wi-Fi connection dialog covering Bambu Lab LAN plus all 17 OrcaSlicer 2.5.3 print-host types (`Moonraker (Klipper)`, `Octo/Klipper`, `PrusaLink`, `PrusaConnect`, `Duet`, `UltiMaker`, `FlashAir`, `AstroBox`, `Repetier`, `MKS`, `ESP3D`, `CrealityPrint`, `Obico`, `Flashforge`, `SimplyPrint`, `Elegoo Link`, `3DPrinterOS`) with reachability test; connection-specific Device tab showing live telemetry (including multi-toolhead `T0`–`T5` temperatures), printer controls, G-code console, direct G-code upload & print start (`Moonraker`, `Octo/Klipper`, `PrusaLink`, `Duet`), and an embedded native Android/iOS WebView (`Mainsail`, `Fluidd`, `OctoPrint`, `PrusaLink`, `Duet Web Control`, etc.); top-bar `Print` dialog with AMS auto-matching and toolhead summary | Checked against local test servers and a live Klipper/Moonraker host; broad physical printer/firmware validation pending. Direct upload supports Open Bamboo Networking (Bambu LAN), Moonraker/Klipper, OctoPrint, PrusaLink, and Duet; other print hosts use their embedded web UI or G-code export |
| AMS drying | Detected AMS 2 Pro and AMS HT; temperature, humidity, time remaining, blocking reasons; start/stop gated by firmware telemetry | Offline validation only, no real heating test. No start during printing, rack/multizone dryers, or humidity-controlled programs |
| Camera | LAN MJPEG and RTSPS/H.264; full screen and reception diagnostics; printer recording/timelapse controls | Local test streams checked; physical cameras/firmware pending. No cloud live camera, local recording, or media management |
| Cloud | Global/China web sign-in, token refresh, iOS Keychain / Android Keystore, account devices, telemetry, print history | **Cloud printing has been removed.** Print transfer/start use local network connections. Real account/cloud tests pending; no MakerWorld/preset synchronization |
| Calibration | Dimensional cube; commands for internal bed, vibration, motor noise calibration | Commands checked offline; flow/pressure-advance test series and other device-specific assistants missing |
| Android | Reusable Flutter UI, Dart domain, native C ABI; NDK `arm64-v8a` build (`16 KB` page-aligned `libplate_bambu.so`); OpenGL ES 3.0 3D viewport with GPU planar build-plate icons, live filament colors, touch/stylus handles, cut plane, connectors, painting, labels, and automatic Activity-resume redraw; `MediaCodec` H.264 & MJPEG camera view; embedded `WebView` for printer web interfaces; Android Keystore (AES-256-GCM) session storage; WebView Bambu sign-in; JNI HTTPS transport | Validated on an `arm64-v8a` Android tablet emulator (API 37.1 `ps16k`); physical Android tablet, stylus, camera, real cloud account, and store distribution testing pending |

The requested **P1S, P2S, X1 Carbon, H2D, H3C, A1, and A1 mini** are in the preset catalog alongside the full registered OrcaSlicer 2.5.3 FFF catalog (**1,209 printer/nozzle profiles** in total, including multi-toolhead machines such as **Snapmaker U1**, **Prusa CORE One INDX**, **Prusa XL**, and IDEX models), with a searchable manufacturer/printer/nozzle selector and first-run setup wizard. Multi-color capabilities (fixed physical toolheads, dynamic AMS/MMU/CFS/ACE slots, or single-color) are read directly from each OrcaSlicer machine profile. This does not claim physical validation of every printer. Device capabilities also depend on model, firmware, and LAN/Developer Mode settings.

Current resource limits: 600,000 triangles per project, import files up to 100 MB, Boolean operations up to 300,000 input triangles, and up to three million preview segments. External desktop post-processing programs are not executed on iPadOS or Android.

Details: [Desktop parity and validation](docs/desktop-parity.md) · [User guide and workflows](docs/user-guide.md).

## Printer communication

Bambu Cloud print upload and print start were removed at the maintainer's request on December 5, 2026. The app no longer imports slicer certificates/private keys, installs cloud-print certificates on printers, or sends cloud print jobs. Updating from an earlier build removes the retired feature's signing credentials and pending-job record from the app's Keychain entries; original files selected by the user are untouched.

Optional cloud sign-in, linked-printer status and print history remain for Bambu accounts. Printing uses local network connections: Open Bamboo Networking LAN (MQTT/FTPS + AMS mapping) for Bambu Lab printers, and direct HTTP APIs (Moonraker/Klipper, Octo/Klipper, PrusaLink, Duet), embedded printer web interfaces (`WebView` / `WKWebView`), or G-code export for other printers. Local model editing, slicing, and preview work completely offline without a cloud account.

## Technical architecture

- `app/lib`: Flutter UI, shared Dart domain (multi-plate, multi-color/AMS/flushing, Wi-Fi host configs), project state, tools, HTTP print-host client, device controls.
- `app/ios/Runner`: UIKit/Metal viewport (with planar GPU plate icons and live filament colors), transform/cut handles, embedded `WKWebView` (`DeviceWebView.swift`), file sharing, camera display, sign-in, Keychain.
- `app/android/app/src/main/kotlin`: OpenGL ES 3.0 viewport on `TextureView` (with planar GPU plate icons, live filament colors, and resume redraw), transform/cut/connector handles, `MediaCodec`/MJPEG camera view, embedded `WebView` (`DeviceWebView.kt`), Android Keystore AES-256-GCM storage, WebView sign-in, JNI HTTPS/camera bridge.
- `Core`: C ABI/JSON bridge to the original C++ slicer, model editing, project format; CoreText outlines on Apple (`TextGeometry.mm`) and FreeType outlines on Android (`TextGeometryAndroid.cpp`); symbol version script (`Core/Android/libplate_bambu.map`).
- `Core/Networking`: statically linked OBN networking/camera components, Apple (`HTTPApple.mm`) and Android JNI (`HTTPAndroid.cpp`, `CameraJniAndroid.cpp`) adapters.
- `scripts`: reproducible source adjustments, preset preparation, iOS and Android NDK (`android_ndk.py`) native builds, packaging.
- `Vendor/OrcaSlicer`: unchanged Git submodule at `40c05129f566f3aef354ef4f9a6b3761fc678365` (v2.5.3), the active engine and profile source.
- `Vendor/BambuStudio`: retained dependency recipes, supplemental H3C/P3C profiles, and their start-code compatibility definitions, unchanged Git submodule at `cf1945fdbcd4b12545b6c32d6d1bc220a032834e` (02.09.02.62).
- `Vendor/OpenBambooNetworking`: unchanged Git submodule at `7292dc23c492fabc2874ce614690595ef430d779` (v2.4.1).

Platform adaptations are generated in `Build/orca-engine-source` and `Build/network-source`; upstream submodules remain unchanged. Native project/slicing operations are serialized. Networking and camera have separate state. Both iPad and Android share the Flutter UI, Dart domain, and C/JSON slicer and networking bridges.

## Build it yourself

Prerequisites: macOS, configured Xcode with iOS Simulator, Flutter with Dart SDK **3.12.2 or newer**, Python 3, Git, Perl, and Ruby/Gem. The first native build needs several GB of storage and takes substantially longer than a Flutter-only build. CMake, Ninja, and native dependencies are pinned in the build scripts.

```sh
git clone --recurse-submodules https://github.com/SvenCarstensen/Orca-Slicer-Mobile.git
cd Orca-Slicer-Mobile
python3 -m venv .tools
.tools/bin/pip install cmake==4.5.1 ninja==1.13.2
GEM_HOME="$PWD/.tools/gems" GEM_PATH="$PWD/.tools/gems" gem install xcodeproj --no-document
python3 scripts/prepare_profiles.py
python3 scripts/build_engine.py --sdk iphonesimulator --jobs 8
python3 scripts/build_network.py --sdk iphonesimulator --jobs 8
python3 scripts/prepare_network_assets.py
python3 scripts/prepare_engine_licenses.py
python3 scripts/package_engine.py --sdk iphonesimulator
GEM_HOME="$PWD/.tools/gems" GEM_PATH="$PWD/.tools/gems" ruby scripts/configure_xcode.rb --link-engine
cd app
flutter pub get
flutter build ios --simulator --debug
```

For a physical iPad, run again from the project directory:

```sh
python3 scripts/build_engine.py --sdk iphoneos --jobs 8
python3 scripts/build_network.py --sdk iphoneos --jobs 8
python3 scripts/package_engine.py --sdk iphoneos
cd app
flutter build ios --release --no-codesign
open ios/Runner.xcworkspace
```

The current release bundle ID is `de.appcreation.orcaslicermobile`; the earlier individual-account build used `de.appcreation.orcamobile`. For a fork, choose your own signing team and bundle ID in Xcode and adjust `scripts/configure_xcode.rb`. The [TestFlight release guide](docs/testflight.md) documents the previous app-scoped manual signing workflow; [App Store preparation](docs/app-store-release.md) records the company-account migration. An unsigned build cannot be installed directly on a physical iPad. TestFlight also requires Apple signing, App Store Connect configuration, and an approved test build; publishing this repository does not complete those steps.

After changes to `Core/`, rebuild and package the native libraries. Run Flutter/Xcode builds that generate the same SwiftPM files sequentially.

### Android tablet build (`arm64-v8a`)

Additional prerequisites for Android: Android SDK (compile/target SDK 36), Android NDK `28.x` (`ANDROID_NDK_HOME` or installed under `$ANDROID_HOME/ndk/`), and JDK 21.

```sh
python3 scripts/prepare_profiles.py
python3 scripts/build_engine.py --sdk android-arm64 --jobs 8
python3 scripts/build_network.py --sdk android-arm64 --jobs 8
python3 scripts/prepare_network_assets.py
python3 scripts/prepare_engine_licenses.py
python3 scripts/package_engine.py --sdk android-arm64
cd app
flutter pub get
flutter build apk --debug --target-platform android-arm64
flutter build apk --release --target-platform android-arm64
```

`scripts/package_engine.py --sdk android-arm64` links a stripped, 16 KB page-aligned `libplate_bambu.so` (exporting only the `bs_*` and JNI bridge symbols) into `app/android/app/src/main/jniLibs/arm64-v8a/libplate_bambu.so`. Passing `--sdk android-x86_64` builds an `x86_64` binary for x86_64 emulators.

## Validation

The Orca migration passes **112 Flutter unit/widget tests** (including 6 Android platform/tablet-layout tests, 6 printer/nozzle setup wizard tests, 4 multi-plate layout/UI tests, 3 printer Wi-Fi connection tests, 7 connection-specific Device tab, top-bar Print, and HTTP host protocol tests, 4 multi-color AMS/toolhead/mixed-filament tests, 8 3MF/model format detection and multi-color desktop 3MF import tests, and desktop 25-icon Prepare toolbar tests across iOS and Android) and static analysis without errors. Every one of the **1,209 printer/nozzle presets** loads in the native engine and produces actual G-code for a small test model. Native regression checks cover geometry, painting, modifier volumes, cut connectors, transforms, adaptive layers, multi-material 3MF, preview, offline MQTT/FTPS, both camera protocols and Keychain/Keystore storage. Seven Bambu print packages also pass ZIP/metadata/checksum validation. The retired cloud-print implementation and its signing/dispatch test suite have been removed. Official web-login interaction is excluded from unattended tests; no real cloud account, printer or AMS is used.

- **iPad Simulator**: All **19 native UIKit/Metal tests** pass, including touch/Pencil handles and polygon bed rendering/hit testing. The native engine and networking libraries build for simulator and device `arm64`.
- **Android tablet emulator (`arm64-v8a`, 16 KB page size)**: Kotlin JVM viewport tests pass (`./gradlew testDebugUnitTest`). All **134 active tests** in `integration_test/orca_regression_test.dart` pass on the emulator (1 opt-in live login-page test skipped), including native OrcaSlicer 2.5.3 slicing, FreeType text extrusion, offline TLS MQTT/FTPS, MJPEG and RTSPS/H.264 `MediaCodec` camera platform views, and Android Keystore session round-trip. Release APK 16 KB page alignment of `libplate_bambu.so` is verified via `zipalign -c -P 16 -v 4`.

Current validation and the earlier Bambu-engine test history are recorded in [desktop parity](docs/desktop-parity.md). No physical-printer, physical iPad, or physical Android tablet compatibility claim is made.

```sh
cd app
flutter analyze
flutter test
# iPad Simulator
flutter test integration_test/orca_regression_test.dart --dart-define=ALL_PRINTER_PROFILES=true -d <iPad-Simulator-ID>
xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug -destination 'platform=iOS Simulator,id=<iPad-Simulator-ID>' -parallel-testing-enabled NO -only-testing:RunnerTests
# Android tablet emulator (arm64-v8a)
(cd android && ./gradlew testDebugUnitTest)
flutter test integration_test/orca_regression_test.dart -d <Android-Emulator-ID>
```

Automated network checks use local test servers or simulated telemetry. They do not sign in to a real Bambu account or trigger physical prints/heating. The explicitly identified test key pair in `app/integration_test/network_fixture.dart` belongs only to the local test printer and is not a trust anchor for the production app.

## Licensing and attribution

These additions use **AGPL-3.0**, like [OrcaSlicer](https://github.com/OrcaSlicer/OrcaSlicer), [Bambu Studio](https://github.com/bambulab/BambuStudio) and [Open Bamboo Networking](https://github.com/ClusterM/open-bamboo-networking); see [LICENSE](LICENSE). Dependencies retain their respective licenses. License texts are in `app/assets/licenses`, upstream sources, and the app license dialog. `app/assets/profiles/sources.json` records preset provenance.

OrcaSlicer, Bambu Lab, Bambu Studio, and printer brands belong to their respective rights holders. Orca Slicer Mobile is an independent project. The upstream slicer, profiles, and toolbar icons retain their original attribution.

The profile importer records 378 repairs/fallbacks for missing or inconsistent upstream defaults and layer-change code in `app/assets/profiles/sources.json`. A replacement process must explicitly list the exact printer/nozzle; missing filament references fall back to the shared Generic PLA preset. Plate selection follows the machine default and a supported temperature entry in its default material. Per-layer extrusion resets are reconciled with relative/absolute E addressing. The imported machine start/end sequences otherwise remain upstream code. Review material and machine settings before printing.
