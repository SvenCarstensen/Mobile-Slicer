> **Independent, unofficial community project. This is not an official OrcaSlicer or Bambu Lab project and is not affiliated with or endorsed by either project or company.**

# Mobile Slicer

**[Join the public iPad beta on TestFlight](https://testflight.apple.com/join/wng8ykQH)** · iPadOS 18 or later · Available outside France

Open the link on your iPad. No email invitation is needed. If you see “Loading presets …” in build 11, check TestFlight for **0.4.0 (12)** or later. [Follow the fix in issue #4](https://github.com/SvenCarstensen/Mobile-Slicer/issues/4).

A free Flutter app for **11-inch and 13-inch Apple Silicon iPads (iPadOS 18 or later)** and **64-bit ARM Android tablets (Android 8.0 / API 26 or later)**.

**[Download Mobile Slicer 0.4.2 for Android](https://github.com/SvenCarstensen/Mobile-Slicer/releases/download/v0.4.2/Mobile-Slicer-0.4.2-17-arm64-v8a.apk)** · [Release notes and SHA-256 checksum](https://github.com/SvenCarstensen/Mobile-Slicer/releases/tag/v0.4.2)

Android slices on the tablet by default. You can also use a [self-hosted Docker server](server/README.md) with OrcaSlicer 2.5.4. The iPad builds from this source require the server for slicing. Earlier TestFlight builds retain their original behavior. No desktop app is required.

| Build | Slicing and model processing | Printer connections |
| --- | --- | --- |
| Independent iPad client | Server required for the workspace and profile catalog | Bambu Lab LAN status, controls, and local `.gcode` upload before server setup. HTTP print hosts and file export in the workspace |
| Community iPad client | Server required for the engine, bundled profile catalog | Direct Bambu Lab LAN and HTTP hosts |
| Community Android client | On-device by default. Remote slicing is optional. Model editing stays on the tablet | Direct Bambu Lab LAN and HTTP hosts |

Use the [prebuilt Docker package for an Intel or AMD NAS](server/README.md#deploy-the-prebuilt-package-on-an-intel-or-amd-nas) or [build the matching server from source](server/README.md#build-from-source). Run the included 20 mm cube check on the server, then open **Settings → Slicing server**. Enter the server URL and access token, test the connection and save it. A remote server receives the model and print settings and generates the machine instructions. Use a server you trust. See [privacy](docs/privacy.md) and [licensing](LICENSING.md).

Both the iPad and Android tablet platform integrations are implemented in this repository. The 0.4.2 interface supports **English, German, French and Spanish**. Documentation is in English.

## Early development snapshot — testers wanted

**Android 0.4.2 (17)** uses [OrcaSlicer 2.5.4](https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v2.5.4). The first launch follows the device language and falls back to English. Choose a language or check the engine version and community credits under **Settings**. Turn on **Advanced settings** above the process preset to access the full list. Switching modes leaves existing values intact. See the [release notes and testing guide](docs/releases/0.4.2.md).

**Version 0.4.1** fixes issues with 3MF modifier settings and closing editing dialogs. This is an early development build. Some desktop features are still in progress. Automated tests cover the iPad simulator and an Android emulator. A Samsung Galaxy Tab (SM-X620) was used to check slicing and layer preview in 0.4.0. We welcome reports from physical iPads, Android tablets, Apple Pencil and stylus users, and different printer and firmware combinations.

You can contact `mail@appcreation.de` or [open a GitHub issue](https://github.com/SvenCarstensen/Mobile-Slicer/issues). See [TestFlight preparation](docs/testflight.md), [App Store drafts](docs/app-store-release.md), [export compliance](docs/export-compliance.md), and [privacy information](docs/privacy.md).

Please include your tablet model (iPad or Android tablet), OS version, printer model, and firmware. Feedback on interaction, import/export, slicing, multi-color printing, LAN/Wi-Fi connectivity, AMS, and camera behavior is welcome. Report bugs with reproducible steps and, where useful, a non-confidential model file. Please do not post invitation email addresses or credentials in public issues.

## Screenshots

Three captures of Mobile Slicer 0.4.0 running on an Android tablet (`arm64-v8a`), showing desktop-style UI, multi-part/multi-color `.3mf` import (`T0`–`T3` on Snapmaker U1), native 4-color slicing with automatic Prime Tower placement, and direct network print confirmation.

### Multi-color 3MF Prepare workspace

![Multi-color 4-part 3MF model prepared on Snapmaker U1 with 25-icon desktop toolbar and Filament grid](docs/images/07-android-multicolor-prepare.jpg)

### Multi-color 3D toolpath preview and Prime Tower

![4-color 3D toolpath preview across 1,250 layers with automatically placed Prime Tower](docs/images/08-android-multicolor-preview.jpg)

### Direct network Print dialog with toolhead assignment

![Start print confirmation dialog showing Octo/Klipper host and T0–T3 toolhead assignment](docs/images/09-android-network-print.jpg)

## Current capabilities

The table describes the community builds. The independent iPad client also supports Bambu Lab LAN status, camera, AMS, printer controls, and plain `.gcode` upload.

| Area | Implemented in this snapshot | Limits / remaining work |
| --- | --- | --- |
| Workspace | Desktop-style OrcaSlicer dark UI with Prepare, Preview, Device, Project, and Calibration tabs; 25-icon desktop Prepare toolbar; first-run and re-openable printer & nozzle setup wizard; side-by-side multi-plate 3D table view (add, switch, delete plates, move or drag objects between plates) on clean grid-free build plates with GPU-rendered planar plate action icons; top-bar **Print** button next to **Export** when a network printer is configured or connected; undo/redo; long-press plate menu; automatic arrangement/orientation; object labels | Not full desktop feature parity |
| Touch, Pencil, and stylus | Tap to select and drag to move; direct move, rotate, and scale handles for single or multiple selections; copy/paste, center, fit, align, distribute | Input paths checked automatically and on simulators/emulators; physical Pencil/stylus testing pending |
| Model editing | Primitives and extruded text; Boolean union, difference, intersection; simplification; splitting; adaptive layer heights; SVG/emboss text, measure, assemble/stack, brim ears, and texture displacement dialogs | No text on curved surfaces or manually painted layer height curve |
| Painting and volumes | Profile-gated multi-color filament painting (with live color swatches), support, seam, and fuzzy skin painting; editable parts, negative volumes, parameter modifiers, support enforcers/blockers | Paints existing triangles; no Smart Fill or adaptive brush subdivision |
| Cuts and connectors | Interactive tilted cut plane; touch/Pencil handles; up to 16 positionable dowels with sockets; one movable/rotatable through dovetail; numeric fit clearances | Parent objects without additional volumes only; cuts reset painting and layer profiles, with undo; printed fits not yet tested |
| Files and projects | STL import/export; content-aware readers for 3MF (including ZIP64, multi-part/multi-color desktop 3MF assemblies with per-part extruders, filament colors, and modifiers/negative/support volumes), STEP, OBJ, AMF, SVG; tablet 3MF preserves plates, transforms, presets, filaments, colors, painting, volumes, settings | STEP/OBJ/AMF need more test files. Desktop 3MF import does not yet import per-face brush painting or embedded project assets. Tablet plate mapping uses a custom 3MF extension |
| Presets, multi-color, and slicing | 1,209 printer/nozzle presets, 3,313 process presets, 8,005 filament presets: the pinned OrcaSlicer 2.5.4 catalog plus Bambu H3C/P3C additions; Orca-profile-driven multi-color printing for Bambu AMS, single-extruder MMU/CFS/ACE, dual-nozzle + AMS, and multi-toolhead/IDEX printers (desktop 2-column `Filament` grid, up to 16 physical/mixed filaments, custom filament colors, `+ Add Mixed Filament`, per-extruder/toolhead mapping, color-aware flushing volumes & prime tower, AMS tray auto-matching and sync); **experimental per-extruder mixed nozzle sizes** with automatic percentage (`%`) line-width conversion, shared layer-height clamping, mandatory acknowledgement, and persistent experimental warnings in Prepare, Preview, and print review; local user presets; native slicing of all plates; standard G-code for transfer | Preset availability is not physical compatibility validation. Mixed nozzle sizes remain experimental in OrcaSlicer 2.5.4 (shared layer height across extruders, experimental Prime Tower). Physical printer validation across all toolchanger/AMS firmware combinations is still pending |
| Preview | Actual G-code moves across all plates; fluid 1-finger 3D rotation and toggleable top view; **two layer handles** with inclusive lower/upper bounds; colors by line type, actual filament color (auto-selected on multi-color plates with toolhead/filament legend), and speed; travel moves | Lines rather than volumetric extrusion tubes; additional desktop filters, pause/color-change editing, detailed costs missing |
| Network, Device, and AMS | Mobile Slicer MQTT/TLS for Bambu Lab LAN (live status, layers, firmware modules, HMS codes, temperatures, fans, lights, speed, pause/resume/cancel, load/unload, RFID, spool options), plus FTPS file listing and plain `.gcode` upload; per-printer Wi-Fi connection dialog covering Bambu Lab LAN plus all 17 OrcaSlicer 2.5.4 print-host types (`Moonraker (Klipper)`, `Octo/Klipper`, `PrusaLink`, `PrusaConnect`, `Duet`, `UltiMaker`, `FlashAir`, `AstroBox`, `Repetier`, `MKS`, `ESP3D`, `CrealityPrint`, `Obico`, `Flashforge`, `SimplyPrint`, `Elegoo Link`, `3DPrinterOS`) with reachability test; connection-specific Device tab showing live telemetry (including multi-toolhead `T0`–`T5` temperatures), printer controls, G-code console, direct G-code upload & print start (`Moonraker`, `Octo/Klipper`, `PrusaLink`, `Duet`), and an embedded native Android/iOS WebView (`Mainsail`, `Fluidd`, `OctoPrint`, `PrusaLink`, `Duet Web Control`, etc.); top-bar **Send G-code** for Bambu LAN and **Print** for supported HTTP hosts | Start a new Bambu print on the printer after upload. HTTP host workflows include direct upload and start for Moonraker/Klipper, OctoPrint, PrusaLink, and Duet. Other hosts use their embedded web UI or file export. Local simulation and a Klipper/Moonraker host have been checked. Bambu hardware and firmware checks remain open |
| AMS drying | Detected AMS 2 Pro and AMS HT; temperature, humidity, time remaining, blocking reasons; start/stop gated by firmware telemetry | Offline validation only, no real heating test. No start during printing, rack/multizone dryers, or humidity-controlled programs |
| Camera | LAN MJPEG and RTSPS/H.264, full screen and reception diagnostics, printer recording and time-lapse controls, and manual listing and sharing of supported MP4/AVI time-lapse clips over FTPS | Local test streams checked. Physical cameras, media storage, and firmware remain to be tested. No cloud live camera or tablet-side recording |
| Calibration | Dimensional cube; commands for internal bed, vibration, motor noise calibration | Commands checked offline; flow/pressure-advance test series and other device-specific assistants missing |
| Android | Reusable Flutter UI, Dart domain, native C ABI; NDK `arm64-v8a` build (`16 KB` page-aligned `libplate_bambu.so`); OpenGL ES 3.0 3D viewport with GPU planar build-plate icons, live filament colors, touch/stylus handles, cut plane, connectors, painting, labels, and automatic Activity-resume redraw; `MediaCodec` H.264 & MJPEG camera view; embedded `WebView` for printer web interfaces; Android Keystore-backed settings storage (AES-256-GCM) | Validated on an `arm64-v8a` Android tablet emulator (API 37.1 `ps16k`); physical Android tablet, stylus, printer camera, and store distribution testing pending |

The requested **P1S, P2S, X1 Carbon, H2D, H3C, A1, and A1 mini** are in the preset catalog alongside the full registered OrcaSlicer 2.5.4 FFF catalog (**1,209 printer/nozzle profiles** in total, including multi-toolhead machines such as **Snapmaker U1**, **Prusa CORE One INDX**, **Prusa XL**, and IDEX models), with a searchable manufacturer/printer/nozzle selector and first-run setup wizard. Multi-color capabilities (fixed physical toolheads, dynamic AMS/MMU/CFS/ACE slots, or single-color) are read directly from each OrcaSlicer machine profile. This does not claim physical validation of every printer. Device capabilities also depend on model, firmware, and LAN/Developer Mode settings.

**Local printer presets.** Open the printer picker and choose **Import OrcaSlicer printer preset …** to review a desktop `.json` or `.orca_printer` bundle. The app saves the selected printer as a separate copy of a matching catalog printer and nozzle. Review the machine start and end G-code before using a preset with custom firmware. See the [import guide](docs/user-guide.md#import-a-desktop-printer-preset) for supported settings and limits.

**Large models.** The app preserves up to 2,097,150 triangles per project and displays a performance notice starting at 500,000 triangles. There is no automatic simplification. Each input file can be up to 100 MiB. Archive limits, the 300,000-triangle Boolean operation limit and the three-million-segment preview limit still apply. Remote slicing of large models requires the matching Docker image.

Details: [Desktop parity and validation](docs/desktop-parity.md) · [User guide and workflows](docs/user-guide.md).

## Printer communication

New printer addresses use HTTPS by default. Legacy local HTTP endpoints need explicit approval per origin. Review the [connection and print checks](docs/user-guide.md#direct-printer-communication) before updating a saved connection.

The app connects directly to Bambu printers on the local network. The former Bambu account sign-in, linked-printer status and cloud history are gone from both platforms. On launch, the update clears old app-owned Bambu session data from the device without contacting Bambu Lab to sign out. Printer status, existing job controls, AMS, camera, and file transfer are available over LAN when the firmware exposes them.

Open **Device** with a Bambu printer selected. Enter the printer IP, serial number and LAN code. For a saved connection, use the printer’s Wi-Fi settings and **Test**. On the independent iPad setup page, **Bambu Lab LAN** opens a temporary connection before slicing server setup. Use **Choose .gcode file** to upload a compatible file from Files. In the workspace use **Send G-code** or **Upload .gcode**. Start the new print on the printer after upload. [LAN setup, capability matrix, and tests](docs/printer-networking.md).

Before the first Bambu LAN connection in independent iPad build 17, choose **Download certificates** or **Import file** in the app. It verifies and stores the public printer certificates for its own connections. Community builds include the printer roots. Available controls depend on firmware and LAN permissions. The app blocks controls when vendor-signed commands are required. **Printer details** shows the active AMS tray or external spool when reported. Enter the printer address manually. Other printer types use supported HTTP APIs, web interfaces or file export. [Set up printer certificates](docs/printer-networking.md#one-time-certificate-setup-on-the-independent-ipad-client).

## Technical architecture

- `app/lib`: Flutter UI, shared Dart domain (multi-plate, multi-color/AMS/flushing, Wi-Fi host configs), project state, tools, HTTP print-host client, device controls.
- `app/ios/Runner`: UIKit/Metal viewport (with planar GPU plate icons and live filament colors), transform/cut handles, embedded `WKWebView` (`DeviceWebView.swift`), file sharing, camera display and Keychain-backed storage.
- `app/android/app/src/main/kotlin`: OpenGL ES 3.0 viewport on `TextureView` (with planar GPU plate icons, live filament colors, and resume redraw), transform/cut/connector handles, `MediaCodec`/MJPEG camera view, embedded `WebView` (`DeviceWebView.kt`), and Android Keystore-backed AES-256-GCM storage.
- `server/` runs the authenticated job API, job workers and Linux OrcaSlicer engine. [Installation, protocol and source access](server/README.md).
- `Core/` provides the C ABI for model editing, project operations and slicing on Linux and Android. Both use FreeType for text outlines.
- `app/lib/services/bambu/` implements LAN MQTT, FTPS, AMS, JPEG and RTSPS. `app/native/printer_tls.c` handles printer TLS with pinned OpenSSL 3.5.10.
- `scripts`: reproducible source adjustments, preset preparation, iOS and Android NDK (`android_ndk.py`) native builds, packaging.
- `Vendor/OrcaSlicer`: unchanged Git submodule at `74449c731fb5ebcbb13dd950aa2016feef83a76c` (v2.5.4), the active engine and profile source.
- `Vendor/BambuStudio`: retained dependency recipes, supplemental H3C/P3C profiles, and their start-code compatibility definitions, unchanged Git submodule at `cf1945fdbcd4b12545b6c32d6d1bc220a032834e` (02.09.02.62).

Engine adaptations are generated in `Build/orca-engine-source`. The two tablet platforms share their Dart printer code. Platform views render camera frames locally.

## Build it yourself

### Independent iPad build

With macOS, Xcode, Flutter, Git, Perl and Python 3 installed, run one of these commands from the repository root.

```sh
python3 scripts/build_store_client.py --simulator
python3 scripts/build_store_client.py --device --no-codesign
python3 scripts/build_store_client.py --ipa
```

The independent client currently uses **0.4.2 (17)**. Build 14 and earlier archives can include the embedded engine. Use the independent packaging path for distribution review. Each build recreates `Build/independent-client/app`. The script checks the assets, native symbols, test plugins and compiled field text. The IPA command requires an Apple signing configuration and exports locally.

To verify a previously exported distribution package without rebuilding it, run `python3 scripts/build_store_client.py --verify-ipa "/path/to/Mobile Slicer.ipa"`. Review the [signed build 17 findings](docs/independent-ipad-review-17.md) and [license boundaries](LICENSING.md) before distribution. Historical reviews cover [build 16](docs/independent-ipad-review-16.md) and [build 15](docs/independent-ipad-review.md).

### Community iPad build

Prerequisites: macOS, configured Xcode with iOS Simulator, Flutter with Dart SDK **3.12.2 or newer**, Python 3, Git, Perl, and Ruby/Gem. The first native build needs several GB of storage and takes substantially longer than a Flutter-only build. CMake, Ninja, and native dependencies are pinned in the build scripts.

```sh
git clone --recurse-submodules https://github.com/SvenCarstensen/Mobile-Slicer.git
cd Mobile-Slicer
python3 -m venv .tools
.tools/bin/pip install cmake==4.5.1 ninja==1.13.2
GEM_HOME="$PWD/.tools/gems" GEM_PATH="$PWD/.tools/gems" gem install xcodeproj --no-document
python3 scripts/prepare_profiles.py
python3 scripts/prepare_profile_fields.py
python3 scripts/prepare_translations.py
python3 scripts/build_network.py --sdk iphonesimulator --jobs 8
python3 scripts/package_engine.py --sdk iphonesimulator
GEM_HOME="$PWD/.tools/gems" GEM_PATH="$PWD/.tools/gems" ruby scripts/configure_xcode.rb
cd app
flutter pub get
flutter build ios --simulator --debug
```

For a physical iPad, run again from the project directory:

```sh
python3 scripts/build_network.py --sdk iphoneos --jobs 8
python3 scripts/package_engine.py --sdk iphoneos
cd app
flutter build ios --release --no-codesign
open ios/Runner.xcworkspace
```

Both iOS (`PRODUCT_BUNDLE_IDENTIFIER`) and Android (`applicationId`) use **`de.appcreation.mobileslicer`** (App Store Connect app `6846671348`). For a fork, choose your own signing team and bundle ID in Xcode and adjust `scripts/configure_xcode.rb`. The [TestFlight release guide](docs/testflight.md) documents the signing and TestFlight workflow; [App Store preparation](docs/app-store-release.md) records the company-account setup. An unsigned build cannot be installed directly on a physical iPad. TestFlight also requires Apple signing, App Store Connect configuration, and an approved test build; publishing this repository does not complete those steps.

After changes to `Core/`, rebuild and package the native libraries. Run Flutter/Xcode builds that generate the same SwiftPM files sequentially.

### Android tablet build (`arm64-v8a`)

Additional prerequisites for Android: Android SDK (compile/target SDK 36), Android NDK `28.x` (`ANDROID_NDK_HOME` or installed under `$ANDROID_HOME/ndk/`), and JDK 21.

```sh
python3 scripts/prepare_profiles.py
python3 scripts/prepare_profile_fields.py
python3 scripts/prepare_translations.py
python3 scripts/build_engine.py --sdk android-arm64 --jobs 8
python3 scripts/build_network.py --sdk android-arm64 --jobs 8
python3 scripts/prepare_engine_licenses.py
python3 scripts/package_engine.py --sdk android-arm64
cd app
flutter pub get
flutter build apk --debug --target-platform android-arm64
flutter build apk --release --target-platform android-arm64 -P disable-abi-filtering=true
```

The release command keeps the project's ABI filter so that Flutter includes only architectures with a packaged slicer. Release builds are unsigned. Align the APK for 16 KB pages and sign it outside Gradle with the existing release key using APK signature schemes v2 and v3. Generate a SHA-256 sidecar for the signed file. From the repository root, run `python3 scripts/verify_android_release.py "$APK" --checksum-file "$APK.sha256"` before distributing it. The check verifies the package, build number, certificate, signature schemes, architecture and alignment.

`scripts/package_engine.py --sdk android-arm64` links a stripped, 16 KB page-aligned `libplate_bambu.so` (exporting the local `bs_*` slicer and `ms_ftp_*` printer TLS entry points) into `app/android/app/src/main/jniLibs/arm64-v8a/libplate_bambu.so`. Passing `--sdk android-x86_64` builds an `x86_64` binary for x86_64 emulators.

OrcaSlicer supplies the base translations for print settings and help text. The three generated catalogs under `app/assets/l10n/` come from the pinned upstream gettext files. Mobile-specific strings and supplemental translations live in `app/lib/l10n/`.

## Validation

For LAN tests, follow [the fixture instructions](docs/printer-networking.md#reproduce-the-checks). Start the host FTPS peer and set up Android port forwarding before running the network test or a regression suite that includes it.

For remote integration tests, start a disposable server from this revision. Use a blank, disposable simulator or emulator. Keep a private JSON file outside version control with `ISOLATED_REMOTE_TEST` set to `"true"`, `REMOTE_TEST_URL` set to the test origin and `REMOTE_TEST_TOKEN` set to a temporary token. Set `QA_DEFINES` to its absolute path. Flutter embeds these values in test builds. Rebuild with the normal entry point afterward, remove the test files and discard the test credentials. Never use production credentials.

```sh
cd app
flutter test integration_test/remote_slicing_test.dart -d "$IPAD_ID" --dart-define-from-file="$QA_DEFINES"
flutter test integration_test/remote_slicing_test.dart -d "$ANDROID_ID" --dart-define-from-file="$QA_DEFINES"
```

### Independent client integration tests

From the repository root on macOS, use a disposable simulator and the server settings file described above. Run these tests sequentially. Only the test staging command includes the integration-test plugin. Rebuild a fresh production variant afterwards.

```sh
python3 -B -m unittest scripts.test_stage_devices scripts.test_stage_independent scripts.test_build_store_client
python3 scripts/build_store_client.py --test-stage
(
  cd Build/independent-client/app
  flutter pub get
  flutter test integration_test/store_start_test.dart -d "$IPAD_ID" --dart-define-from-file="$QA_DEFINES"
  flutter test integration_test/remote_slicing_test.dart -d "$IPAD_ID" --dart-define-from-file="$QA_DEFINES"
  flutter test integration_test/store_print_host_test.dart -d "$IPAD_ID"
)
python3 scripts/build_store_client.py --simulator
```

### Current remote checks

The Linux ARM64 Docker service was built from source and installed from its own source download. The iPad Pro M5 simulators (11-inch community client and 13-inch independent client) and an Android ARM64 emulator processed a 20 mm cube. The checks cover G-code, layers, project save and import, protected settings and rejection of an invalid token. Android also produced a local slice. The 13-inch test exercised the setup screen, connection test and printer wizard. The iPad community regression verified all 1,209 printer and nozzle profiles and sliced a representative subset. Hardware printing, a physical tablet, a production HTTPS proxy and Linux x86-64 were outside these runs.

### Earlier on-device results

The following measurements and coverage numbers predate the server change. On December 17, 2026, the 0.4.2 (14) development build used OrcaSlicer 2.5.4 to produce G-code with all **1,209 printer and nozzle profiles** on both platforms. Each integration run skipped one opt-in test that opens the live login page. These runs used disposable test devices with the protected-storage tests enabled.

| Suite | Passed | What it checks |
| --- | ---: | --- |
| Flutter unit and widget tests | 260 | Settings layout in four languages, per-filament edits, project history, layer preview, AMS, print confirmations, camera lifecycle and host protocols |
| iPad Pro 11-inch (M5) simulator, iPadOS 27 | 1,268 | Full profile catalog, native slicing and cancellation, 3MF import, editing, platform views, LAN protocols and Keychain |
| Android tablet emulator, API 37.1, arm64, 16 KB pages | 1,268 | Same integration suite, including Android WebView, camera decoding and Keystore |
| iOS XCTest | 33 | Metal viewport, cut planes, gestures, camera frames, web navigation and storage |
| Android JVM | 23 | Projection, transforms, picking, cut handles, painting, build plates and sign-in origins |

The [archive check](scripts/verify_ios_archive.py) verifies the printer TLS exports in a stripped iPad executable. The independent packaging script also checks for excluded assets and native code. See the [validation history](docs/desktop-parity.md) for previous package and device checks.

### Run the community regression suite

Build the simulator and Android native libraries as described above before testing changes to `Core/`. Set `IPAD_ID` and `ANDROID_ID` to the identifiers of a booted simulator and emulator from `flutter devices`. Use dedicated test devices because Flutter installs a debug test app. The isolated secure-storage test replaces and deletes test credentials. Omit its flag on devices with saved printer settings. Omit `--dart-define=ALL_PRINTER_PROFILES=true` to slice a smaller representative set while still validating every profile.

```sh
cd app
flutter analyze --no-fatal-infos
flutter test --coverage --coverage-path=coverage/unit.info
flutter test integration_test/orca_regression_test.dart -d "$ANDROID_ID" \
  --dart-define=ALL_PRINTER_PROFILES=true --dart-define=ISOLATED_SECURITY_STORAGE_TEST=true --coverage --coverage-path=coverage/android.info
flutter test integration_test/orca_regression_test.dart -d "$IPAD_ID" --dart-define-from-file="$QA_DEFINES" \
  --dart-define=ALL_PRINTER_PROFILES=true --dart-define=ISOLATED_SECURITY_STORAGE_TEST=true --coverage --coverage-path=coverage/ipad.info
python3 ../scripts/mobile_coverage.py coverage/unit.info coverage/android.info coverage/ipad.info

(cd android && ./gradlew :app:testDebugUnitTest)
# Restore the app entry point after running integration_test.
flutter build ios --simulator --debug -t lib/main.dart
xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -configuration Debug \
  -destination "platform=iOS Simulator,id=$IPAD_ID" -parallel-testing-enabled NO \
  -only-testing:RunnerTests -enableCodeCoverage YES
```

For comparison, in the December 16 build, Flutter unit and widget tests covered **76.99%** of reported Dart lines, up from **66.13%**. Combining their LCOV data with both integration runs covered **82.69%** (9,031 of 10,922 lines). The report counts each `lib/` source line once across all three runs. Use reports from the same revision. The generated list of printer constants has no separate LCOV entry.

In that earlier build, Xcode measured **73.90%** line coverage across the eight Swift files in `app/ios/Runner` during XCTest. Kotlin and C++ line coverage were not measured. The results describe simulator, emulator and offline tests. Physical tablets, an Apple Pencil and real printers need separate validation.

Automated network checks use local test servers or simulated telemetry. The automated fixtures do not trigger physical printing or heating. The explicitly identified test key pair in `app/integration_test/network_fixture.dart` belongs only to the local test printer and is not a trust anchor for the production app.

## Licensing and attribution

The independent app code is available under the [MIT license](app/LICENSE) within the scope of the [client notice](app/NOTICE.md). The [Docker service](server/LICENSE), Orca integration and community builds that include AGPL components are subject to AGPLv3 terms. Read [LICENSING.md](LICENSING.md) before redistributing. The [OrcaSlicer](https://github.com/OrcaSlicer/OrcaSlicer) and [Bambu Studio](https://github.com/bambulab/BambuStudio) sources, dependencies and presets retain their respective licenses. See `app/assets/licenses`, the app license dialog and `app/assets/profiles/sources.json` for notices and provenance.

OrcaSlicer, Bambu Lab, Bambu Studio, and printer brands belong to their respective rights holders. Mobile Slicer is an independent project with its own original app icon (`docs/branding/mobile-slicer-icon-v1.png`). The upstream slicer engine, profiles, and toolbar icons retain their original attribution.

The profile importer records 378 repairs/fallbacks for missing or inconsistent upstream defaults and layer-change code in `app/assets/profiles/sources.json`. A replacement process must explicitly list the exact printer/nozzle; missing filament references fall back to the shared Generic PLA preset. Plate selection follows the machine default and a supported temperature entry in its default material. Per-layer extrusion resets are reconciled with relative/absolute E addressing. The imported machine start/end sequences otherwise remain upstream code. Review material and machine settings before printing.
