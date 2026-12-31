> **Independent, unofficial community project. This is not an official OrcaSlicer or Bambu Lab project and is not affiliated with or endorsed by either project or company.**

# Mobile Slicer

**[Join the public iPad beta on TestFlight](https://testflight.apple.com/join/wng8ykQH)** · iPadOS 18 or later · Available outside France

Open the link on your iPad to install the beta or update an existing copy. No email invitation is needed.

A free Flutter app for **11-inch and 13-inch Apple Silicon iPads (iPadOS 18 or later)** and **64-bit ARM Android tablets (Android 8.0 / API 26 or later)**.

**[Download Mobile Slicer 0.4.2 (25) for Android](https://github.com/SvenCarstensen/Mobile-Slicer/releases/download/v0.4.2-25/Mobile-Slicer-0.4.2-25-arm64-v8a.apk)** · [Release notes and SHA-256 checksum](https://github.com/SvenCarstensen/Mobile-Slicer/releases/tag/v0.4.2-25)

Android build 25 uses the GPU to draw the shaded **Preview → 3D**, including optional travel moves. Android tries Vulkan first, with OpenGL ES fallback. The renderer reuses geometry during rotation, zoom and layer selection. The preview JSON limit has increased from 96 MiB to 256 MiB. The current iPad source includes the GPU preview using Metal. Physical tablet performance testing is pending. [Build 25 changes and testing guide](docs/releases/0.4.2.md#build-25-on-android)

In **Prepare**, drag with two fingers to pan between print plates. Pinch or spread to zoom around the midpoint between your fingers.

The Device tab can remember LAN printer connections across app restarts. On Android, you can also navigate with a mouse on desktop setups such as Samsung DeX. Hold the middle mouse button and drag to pan, or scroll to zoom around the pointer. Both controls work in **Prepare** and in **Preview**, including its **Top view**. Synthetic mouse input was verified on an Android emulator. Physical Samsung DeX validation is pending.

Both editions slice on the tablet by default. Choose a printer, import a model and slice without a computer or network connection. To offload slicing, open **Settings → Slicing server**. An existing enabled server connection stays selected after an update.

| Platform | Slicing options | Printer connections |
| --- | --- | --- |
| iPad | On-device, paired Mobile Slicer Helper, or self-hosted Docker service | Direct Bambu Lab LAN and HTTP hosts |
| Android | On-device or self-hosted server | Direct Bambu Lab LAN and HTTP hosts |

**Use a computer with iPad.** Open [Mobile Slicer Helper](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/desktop-helpers.md) on your Mac, Windows PC or Linux computer. In the iPad’s slicing server settings, tap **Find a computer**, choose its name and compare the two six-digit codes. Approve the matching request on the computer. If discovery is blocked, open **Connect iPad** on the computer and scan its QR code from the app. A [self-hosted Docker service](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md) can also be configured with its address and token. Remote slicing sends the model and print settings to the selected computer. See [privacy](docs/privacy.md).

On iPad, update to **0.4.2 (24)** in TestFlight. See the [TestFlight build history](docs/testflight.md).

Both the iPad and Android tablet platform integrations are implemented in this repository. The 0.4.2 interface supports **English, German, French and Spanish**. Documentation is in English.

## Early development snapshot — testers wanted

Android **0.4.2 (25)** and iPad **0.4.2 (24)** use [OrcaSlicer 2.5.4](https://github.com/OrcaSlicer/OrcaSlicer/releases/tag/v2.5.4). The first launch follows the device language and falls back to English. Choose a language or check the engine version and community credits under **Settings**. Turn on **Advanced settings** above the process preset to access the full list. Switching modes leaves existing values intact. See the [release notes and testing guide](docs/releases/0.4.2.md).

**Version 0.4.1** fixes issues with 3MF modifier settings and closing editing dialogs. This is an early development build. Some desktop features are still in progress. Automated tests cover the iPad simulator and an Android emulator. A Samsung Galaxy Tab (SM-X620) was used to check slicing and layer preview in 0.4.0. We welcome reports from physical iPads, Android tablets, Apple Pencil and stylus users, and different printer and firmware combinations.

You can contact `mail@appcreation.de` or [open a GitHub issue](https://github.com/SvenCarstensen/Mobile-Slicer/issues). See [TestFlight preparation](docs/testflight.md), [App Store drafts](docs/app-store-release.md), [export compliance](docs/export-compliance.md), and [privacy information](docs/privacy.md).

Please include your tablet model (iPad or Android tablet), OS version, printer model, and firmware. Feedback on interaction, import/export, slicing, multi-color printing, LAN/Wi-Fi connectivity, AMS, and camera behavior is welcome. Report bugs with reproducible steps and, where useful, a non-confidential model file. Please do not post invitation email addresses or credentials in public issues.

### Project compatibility

The [tablet guide](docs/user-guide.md#painting-volumes-and-cutting) covers Smart Fill, Paint Bucket, Height Range, per-plate pauses and manual filament changes, and optional Snapmaker U1 material and color sync over local Moonraker. Use build 19 or later on both tablets when exchanging 3MF projects with layer events or dense painting. The [desktop Helper 0.4.2](https://github.com/SvenCarstensen/Mobile-Slicer-Core/releases/tag/v0.4.2) already supports both features. Older Docker deployments need a [server](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md#connect-a-tablet) that advertises `layer_events` and `dense_facet_paint`.

## Screenshots

Three captures of Mobile Slicer 0.4.0 running on an Android tablet (`arm64-v8a`), showing desktop-style UI, multi-part/multi-color `.3mf` import (`T0`–`T3` on Snapmaker U1), native 4-color slicing with automatic Prime Tower placement, and direct network print confirmation.

### Multi-color 3MF Prepare workspace

![Multi-color 4-part 3MF model prepared on Snapmaker U1 with 25-icon desktop toolbar and Filament grid](docs/images/07-android-multicolor-prepare.jpg)

### Multi-color 3D toolpath preview and Prime Tower

![4-color 3D toolpath preview across 1,250 layers with automatically placed Prime Tower](docs/images/08-android-multicolor-preview.jpg)

### Direct network Print dialog with toolhead assignment

![Start print confirmation dialog showing Octo/Klipper host and T0–T3 toolhead assignment](docs/images/09-android-network-print.jpg)

## Current capabilities

The table describes the shared workspace and on-device engine. The independent iPad client also supports Bambu Lab LAN status, camera, AMS, printer controls, and plain `.gcode` upload.

| Area | Implemented in this snapshot | Limits / remaining work |
| --- | --- | --- |
| Workspace | Desktop-style OrcaSlicer dark UI with Prepare, Preview, Device, Project, and Calibration tabs; 25-icon desktop Prepare toolbar; first-run and re-openable printer & nozzle setup wizard; side-by-side multi-plate 3D table view (add, switch, delete plates, move or drag objects between plates) on clean grid-free build plates with GPU-rendered planar plate action icons; top-bar **Print** button next to **Export** when a network printer is configured or connected; undo/redo; long-press plate menu; automatic arrangement/orientation; object labels | Not full desktop feature parity |
| Touch, Pencil, and stylus | Tap to select and drag to move; direct move, rotate, and scale handles for single or multiple selections; copy/paste, center, fit, align, distribute | Input paths checked automatically and on simulators/emulators; physical Pencil/stylus testing pending |
| Model editing | Primitives and extruded text; Boolean union, difference, intersection; simplification; splitting; adaptive layer heights; SVG/emboss text, measure, assemble/stack, brim ears, and texture displacement dialogs | No text on curved surfaces or manually painted layer height curve |
| Painting and volumes | Brush, Smart Fill, Paint Bucket and Height Range for supported filament, support, seam and fuzzy skin painting. Editable parts, negative volumes, parameter modifiers and support enforcers/blockers | Existing triangles only, without adaptive subdivision |
| Cuts and connectors | Interactive tilted cut plane; touch/Pencil handles; up to 16 positionable dowels with sockets; one movable/rotatable through dovetail; numeric fit clearances | Parent objects without additional volumes only; cuts reset painting and layer profiles, with undo; printed fits not yet tested |
| Files and projects | STL import/export; content-aware readers for 3MF (including ZIP64, multi-part/multi-color desktop 3MF assemblies with per-part extruders, filament colors, and modifiers/negative/support volumes), STEP, OBJ, AMF, SVG; tablet 3MF preserves plates, transforms, presets, filaments, colors, painting, volumes, settings | STEP/OBJ/AMF need more test files. Desktop 3MF import does not yet import per-face brush painting or embedded project assets. Tablet plate mapping uses a custom 3MF extension |
| Presets, multi-color, and slicing | 1,209 printer/nozzle presets, 3,313 process presets, 8,005 filament presets: the pinned OrcaSlicer 2.5.4 catalog plus Bambu H3C/P3C additions; Orca-profile-driven multi-color printing for Bambu AMS, single-extruder MMU/CFS/ACE, dual-nozzle + AMS, and multi-toolhead/IDEX printers (desktop 2-column `Filament` grid, up to 16 physical/mixed filaments, custom filament colors, `+ Add Mixed Filament`, per-extruder/toolhead mapping, color-aware flushing volumes & prime tower, AMS tray auto-matching and sync); **experimental per-extruder mixed nozzle sizes** with automatic percentage (`%`) line-width conversion, shared layer-height clamping, mandatory acknowledgement, and persistent experimental warnings in Prepare, Preview, and print review; local user presets; native slicing of all plates; standard G-code for transfer | Preset availability is not physical compatibility validation. Mixed nozzle sizes remain experimental in OrcaSlicer 2.5.4 (shared layer height across extruders, experimental Prime Tower). Physical printer validation across all toolchanger/AMS firmware combinations is still pending |
| Preview | Actual G-code across all plates, GPU-rendered shaded 3D toolpaths and travel moves in Android build 25 (Vulkan or OpenGL ES) and the current iPad source (Metal), one-finger rotation, top view, inclusive layer handles, colors by line type, filament or speed, pauses and manual filament changes by height | CPU rendering for top view and GPU fallback. Preview JSON up to 256 MiB in Android build 25 and the current iPad source. Three-million-segment limit. Layer events require compatible profiles. Manual changes require a single filament. Volumetric extrusion, some desktop filters and detailed costs remain open |
| Network, Device, and AMS | Mobile Slicer MQTT/TLS for Bambu Lab LAN (live status, layers, firmware modules, HMS codes, temperatures, fans, lights, speed, pause/resume/cancel, load/unload, RFID, spool options), plus FTPS file listing and plain `.gcode` upload; per-printer Wi-Fi connection dialog covering Bambu Lab LAN plus all 17 OrcaSlicer 2.5.4 print-host types (`Moonraker (Klipper)`, `Octo/Klipper`, `PrusaLink`, `PrusaConnect`, `Duet`, `UltiMaker`, `FlashAir`, `AstroBox`, `Repetier`, `MKS`, `ESP3D`, `CrealityPrint`, `Obico`, `Flashforge`, `SimplyPrint`, `Elegoo Link`, `3DPrinterOS`) with reachability test; connection-specific Device tab showing live telemetry (including multi-toolhead `T0`–`T5` temperatures), printer controls, G-code console, direct G-code upload & print start (`Moonraker`, `Octo/Klipper`, `PrusaLink`, `Duet`), and an embedded native Android/iOS WebView (`Mainsail`, `Fluidd`, `OctoPrint`, `PrusaLink`, `Duet Web Control`, etc.); top-bar **Send G-code** for Bambu LAN and **Print** for supported HTTP hosts | Start a new Bambu print on the printer after upload. HTTP host workflows include direct upload and start for Moonraker/Klipper, OctoPrint, PrusaLink, and Duet. Other hosts use their embedded web UI or file export. Local simulation and a Klipper/Moonraker host have been checked. Bambu hardware and firmware checks remain open |
| AMS drying | Detected AMS 2 Pro and AMS HT; temperature, humidity, time remaining, blocking reasons; start/stop gated by firmware telemetry | Offline validation only, no real heating test. No start during printing, rack/multizone dryers, or humidity-controlled programs |
| Camera | LAN MJPEG and RTSPS/H.264, full screen and reception diagnostics, printer recording and time-lapse controls, and manual listing and sharing of supported MP4/AVI time-lapse clips over FTPS | Local test streams checked. Physical cameras, media storage, and firmware remain to be tested. No cloud live camera or tablet-side recording |
| Calibration | Dimensional cube; commands for internal bed, vibration, motor noise calibration | Commands checked offline; flow/pressure-advance test series and other device-specific assistants missing |
| Android | Reusable Flutter UI, Dart domain, native C ABI; NDK `arm64-v8a` build (`16 KB` page-aligned `libplate_bambu.so`); OpenGL ES 3.0 Prepare viewport with GPU planar build-plate icons, live filament colors, touch/stylus handles, cut plane, connectors, painting, labels, and automatic Activity-resume redraw; `MediaCodec` H.264 & MJPEG camera view; embedded `WebView` for printer web interfaces; Android Keystore-backed settings storage (AES-256-GCM) | Validated on an `arm64-v8a` Android tablet emulator (API 37.1 `ps16k`); physical Android tablet, stylus, printer camera, and store distribution testing pending |

The requested **P1S, P2S, X1 Carbon, H2D, H3C, A1, and A1 mini** are in the preset catalog alongside the full registered OrcaSlicer 2.5.4 FFF catalog (**1,209 printer/nozzle profiles** in total, including multi-toolhead machines such as **Snapmaker U1**, **Prusa CORE One INDX**, **Prusa XL**, and IDEX models), with a searchable manufacturer/printer/nozzle selector and first-run setup wizard. Multi-color capabilities (fixed physical toolheads, dynamic AMS/MMU/CFS/ACE slots, or single-color) are read directly from each OrcaSlicer machine profile. This does not claim physical validation of every printer. Device capabilities also depend on model, firmware, and LAN/Developer Mode settings.

**Local printer presets.** Open the printer picker and choose **Import OrcaSlicer printer preset …** to review a desktop `.json` or `.orca_printer` bundle. The app saves the selected printer as a separate copy of a matching catalog printer and nozzle. Review the machine start and end G-code before using a preset with custom firmware. See the [import guide](docs/user-guide.md#import-a-desktop-printer-preset) for supported settings and limits.

**Large models.** The app preserves up to 2,097,150 triangles per project and displays a performance notice starting at 500,000 triangles. There is no automatic simplification. Each input file can be up to 100 MiB. Archive limits, the 300,000-triangle Boolean operation limit and the three-million-segment preview limit still apply. For remote slicing of large models, use a current Helper or Docker image.

Details: [Desktop parity and validation](docs/desktop-parity.md) · [User guide and workflows](docs/user-guide.md).

## Printer communication

New printer addresses use HTTPS by default. Legacy local HTTP endpoints need explicit approval per origin. Review the [connection and print checks](docs/user-guide.md#direct-printer-communication) before updating a saved connection.

The app connects directly to Bambu printers on the local network. The former Bambu account sign-in, linked-printer status and cloud history are gone from both platforms. On launch, the update clears old app-owned Bambu session data from the device without contacting Bambu Lab to sign out. Printer status, existing job controls, AMS, camera, and file transfer are available over LAN when the firmware exposes them.

Open **Device** with a Bambu printer selected. Enter the printer IP, serial number and LAN code. Leave **Remember printer** selected to reuse these details after restarting the app. Clear it for a single session. You can also test and save a print destination in the printer’s Wi-Fi settings. On the independent iPad setup page, **Bambu Lab LAN** works before slicing server setup. Use **Choose .gcode file** to upload a compatible file from Files. In the workspace use **Send G-code** or **Upload .gcode**. Start the new print on the printer after upload. [LAN setup, capability matrix, and tests](docs/printer-networking.md).

Before the first Bambu LAN connection in the independent iPad client, choose **Download certificates** or **Import file** in the app. It verifies and stores the public printer certificates for its own connections. Community builds include the printer roots. Available controls depend on firmware and LAN permissions. The app blocks controls when vendor-signed commands are required. **Printer details** shows the active AMS tray or external spool when reported. Enter the printer address manually. Other printer types use supported HTTP APIs, web interfaces or file export. [Set up printer certificates](docs/printer-networking.md#one-time-certificate-setup-on-the-independent-ipad-client).

## Technical architecture

- `app/lib`: Flutter UI, shared Dart domain (multi-plate, multi-color/AMS/flushing, Wi-Fi host configs), project state, tools, HTTP print-host client, device controls.
- `app/ios/Runner`: UIKit/Metal viewport (with planar GPU plate icons and live filament colors), transform/cut handles, embedded `WKWebView` (`DeviceWebView.swift`), file sharing, camera display and Keychain-backed storage.
- `app/android/app/src/main/kotlin`: OpenGL ES 3.0 Prepare viewport on `TextureView` (with planar GPU plate icons, live filament colors, and resume redraw), transform/cut/connector handles, `MediaCodec`/MJPEG camera view, embedded `WebView` (`DeviceWebView.kt`), and Android Keystore-backed AES-256-GCM storage. `ToolpathGpu.kt` selects Vulkan 1.0 for the 3D toolpath preview, with OpenGL ES 3.0 fallback if Vulkan initialization or mesh upload fails.
- `app/android/app/src/main/cpp`: Vulkan 1.0 toolpath renderer and shaders, built into `libtoolpath_vulkan.so`.
- `app/lib/services/bambu/` implements LAN MQTT, FTPS, AMS, JPEG and RTSPS. `app/native/printer_tls.c` handles printer TLS with pinned OpenSSL 3.5.10.
- [Mobile Slicer Core](https://github.com/SvenCarstensen/Mobile-Slicer-Core) owns the AGPL engine integration, desktop installers, Docker service, native engine libraries, upstream submodules, profiles, translations and generated interfaces. The app pins an exact [Core revision](scripts/core_revision.txt).
- The optional independent, remote-only iPad edition uses the versioned HTTPS API. That edition builds without a Core checkout. It checks the reviewed [field digest](scripts/portable_field.sha256) before using setting identifiers from a helper.

## Build it yourself

Flutter builds run directly from `app/` share the default version in `app/pubspec.yaml`. The iPad packaging commands below set their own build numbers when staging each edition.

### iPad with local slicing

On macOS with Xcode, Flutter, Python 3.12+, Git, CMake, Ninja and Perl, run one of these commands from the repository root.

```sh
python3 scripts/build_store_client.py --simulator
python3 scripts/build_store_client.py --device --no-codesign
python3 scripts/build_store_client.py --ipa
```

These commands prepare the pinned Core, bundle the printer and material presets, and build **0.4.2 (25)** under `Build/ipad-local/app`. The package checks verify the linked slicing and printer interfaces and bundled presets. The IPA command requires a signing configuration and exports locally. Use `--verify-ipa "/path/to/Mobile Slicer.ipa"` to check a signed export.

For Flutter development and simulator tests from `app/`, prepare the checkout first with `python3 scripts/prepare_ios.py --sdk iphonesimulator`. Use `--sdk iphoneos` for hardware. After preparing an SDK, add `--reuse-native` to the packaging command to reuse its verified archives. The [distribution guide](LICENSING.md) covers the bundled engine and matching source.

### Independent iPad build

For the remote-only edition, add `--independent` to the build or verification command. This stages build 18 under `Build/independent-client/app`, excludes the engine and upstream catalogs, and checks the package against the independent-client allowlist. See the [build 17 review](docs/independent-ipad-review-17.md) for the scope of the historical distribution review.

### Android with local slicing

Use Flutter, Python 3.12+, Git, CMake, Ninja, a JDK and the Android SDK with NDK 28.2.13676358 and SDK CMake 3.22.1. Gradle builds the Vulkan toolpath renderer with SDK CMake and uses the NDK’s `glslc` to compile its shaders to SPIR-V. Run from the repository root on a build host with the native toolchain. The preparation step fetches the pinned Core revision into `Build/`, checks the field digest, stages the catalog and builds the ARM64 library.

```sh
python3 scripts/prepare_android.py --jobs 4
cd app
flutter pub get
flutter build apk --debug --target-platform android-arm64
```

Use `--core /path/to/Mobile-Slicer-Core` to reuse an exact, clean local checkout. Use `--reuse-native` only with the matching native build. For Dart-only tests, `python3 scripts/prepare_android.py --assets-only` skips the native build and vendor checkouts. A generated catalog and an Android library are ignored build inputs. For the ARM64 release, run `flutter build apk --release --target-platform android-arm64 -Pdisable-abi-filtering=true` before signing. This preserves the project's ARM64 ABI filter. Keep signing keys outside both repositories. Use [the Android checks](scripts/verify_android_release.py) and supply the matching source of both repositories when distributing a combined APK.

## Validation

For LAN tests, follow [the fixture instructions](docs/printer-networking.md#reproduce-the-checks). Start the host FTPS peer and set up Android port forwarding before running the network test or a regression suite that includes it.

For remote integration tests, start a disposable server from the pinned Core revision. Use a blank, disposable simulator or emulator. Keep a private JSON file outside version control with `ISOLATED_REMOTE_TEST` set to `"true"`, `REMOTE_TEST_URL` set to the test origin and `REMOTE_TEST_TOKEN` set to a temporary token. Set `QA_DEFINES` to its absolute path. Flutter embeds these values in test builds. Rebuild with the normal entry point afterward, remove the test files and discard the test credentials. Never use production credentials.

```sh
cd app
flutter test integration_test/remote_slicing_test.dart -d "$ANDROID_ID" --dart-define-from-file="$QA_DEFINES"
```

For the local-capable iPad, run the following from `app/` on a fresh simulator after [preparing the iPad engine](#ipad-with-local-slicing). The first test slices a cube, checks G-code, the print package and layer preview, and needs no server. Supply the disposable remote settings to exercise switching in the same suite.

```sh
flutter test integration_test/remote_slicing_test.dart -d "$IPAD_ID"
flutter test integration_test/engine_contract_test.dart -d "$IPAD_ID"
```

### Independent client integration tests

From the repository root on macOS, use a disposable simulator and the server settings file described above. Run these tests sequentially. Only the test staging command includes the integration-test plugin. Rebuild a fresh production variant afterwards.

```sh
python3 -B -m unittest scripts.test_stage_devices scripts.test_stage_independent scripts.test_build_store_client
python3 scripts/build_store_client.py --independent --test-stage
(
  cd Build/independent-client/app
  flutter pub get
  flutter test integration_test/store_start_test.dart -d "$IPAD_ID" --dart-define-from-file="$QA_DEFINES"
  flutter test integration_test/remote_slicing_test.dart -d "$IPAD_ID" --dart-define-from-file="$QA_DEFINES"
  for feature in layer_events paint_tools dense_mesh u1_sync; do
    flutter test "integration_test/${feature}_test.dart" -d "$IPAD_ID" --dart-define-from-file="$QA_DEFINES"
  done
  flutter test integration_test/store_print_host_test.dart -d "$IPAD_ID"
)
python3 scripts/build_store_client.py --independent --simulator
```

Run the same feature tests from `app/` on a disposable Android emulator with `--dart-define=ISOLATED_REMOTE_TEST=true` to exercise local slicing. To run the layer event test against Docker on Android, also supply `--dart-define=LAYER_EVENTS_TEST_REMOTE=true` and the remote test settings.

The U1 test uses a simulated Moonraker server. For an optional read-only check, run `integration_test/u1_live_read_test.dart` with the same options and a local `U1_TEST_ORIGIN` Dart define. Use a U1 with loaded materials supported by the stock 0.4 mm preset. Omit credentials. An HTTP origin explicitly opts in to plaintext on the trusted LAN for this test.

### Current remote checks

See the [layer event, region painting and U1 checks](docs/desktop-parity.md#layer-events-region-painting-and-u1-filament-sync) for the latest development tests. Each server accepts one active job at a time. Run tests on multiple devices sequentially or use a separate server for each.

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

The [archive check](scripts/verify_ios_archive.py) verifies slicing and printer TLS exports in a stripped iPad executable. Use `--independent` for a remote-only archive. The independent packaging script also checks for excluded assets and native code. See the [validation history](docs/desktop-parity.md) for previous package and device checks.

### Android regression suite

Prepare the Android build above. Use a disposable emulator with a matching ABI. The isolated secure-storage test replaces and deletes test credentials. Omit its flag on devices with saved printer settings.

```sh
cd app
flutter analyze --no-fatal-infos
flutter test --coverage --coverage-path=coverage/unit.info
flutter test integration_test/orca_regression_test.dart -d "$ANDROID_ID" --dart-define=ALL_PRINTER_PROFILES=true --dart-define=ISOLATED_SECURITY_STORAGE_TEST=true --coverage --coverage-path=coverage/android.info
(cd android && ./gradlew :app:testDebugUnitTest)
```

For comparison, in the December 16 build, Flutter unit and widget tests covered **76.99%** of reported Dart lines, up from **66.13%**. Combining their LCOV data with both integration runs covered **82.69%** (9,031 of 10,922 lines). The report counts each `lib/` source line once across all three runs. Use reports from the same revision. The generated list of printer constants has no separate LCOV entry.

In that earlier build, Xcode measured **73.90%** line coverage across the eight Swift files in `app/ios/Runner` during XCTest. Kotlin and C++ line coverage were not measured. The results describe simulator, emulator and offline tests. Physical tablets, an Apple Pencil and real printers need separate validation.

Automated network checks use local test servers or simulated telemetry. The automated fixtures do not trigger physical printing or heating. The explicitly identified test key pair in `app/integration_test/network_fixture.dart` belongs only to the local test printer and is not a trust anchor for the production app.

## Licensing and attribution

The independent app code is available under the [MIT license](LICENSE) within the scope of the [client notice](app/NOTICE.md). The [Core repository](https://github.com/SvenCarstensen/Mobile-Slicer-Core) uses AGPL-3.0 for the engine integration, helper and Docker service. Local-capable iPad and Android builds include AGPL components. Read [LICENSING.md](LICENSING.md) before redistributing. The [OrcaSlicer](https://github.com/OrcaSlicer/OrcaSlicer) and [Bambu Studio](https://github.com/bambulab/BambuStudio) sources, dependencies and presets retain their respective licenses. See `app/assets/licenses`, the app license dialog and `app/assets/profiles/sources.json` for notices and provenance.

OrcaSlicer, Bambu Lab, Bambu Studio, and printer brands belong to their respective rights holders. Mobile Slicer is an independent project with its own original app icon (`docs/branding/mobile-slicer-icon-v1.png`). The upstream slicer engine, profiles, and toolbar icons retain their original attribution.

The profile importer records 378 repairs/fallbacks for missing or inconsistent upstream defaults and layer-change code in `app/assets/profiles/sources.json`. A replacement process must explicitly list the exact printer/nozzle; missing filament references fall back to the shared Generic PLA preset. Plate selection follows the machine default and a supported temperature entry in its default material. Per-layer extrusion resets are reconciled with relative/absolute E addressing. The imported machine start/end sequences otherwise remain upstream code. Review material and machine settings before printing.
