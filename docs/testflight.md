# TestFlight release

This is an independent, unofficial project, not affiliated with or endorsed by OrcaSlicer or Bambu Lab.

## Local-capable iPad build 0.4.2 (27)

On January 2, 2027, App Store Connect showed **Testing** for build 27 in [Public beta (outside France)](https://testflight.apple.com/join/wng8ykQH). Automatic tester notifications were enabled.

Build 27 doubles the GPU geometry limit to 256 MiB. The 3D toolpath preview lowers its resolution during rotation and zoom, then returns to full detail when you pause. Try seven, eight and nine copies of 3DBenchy with the same 0.20 mm profile and report when rotation starts to stutter. [Build 27 changes and Benchy testing guide](releases/0.4.2.md#build-27-on-ipad-and-android)

## Local-capable iPad build 0.4.2 (26)

On December 31, 2026, App Store Connect showed **Testing** for build 26 in [Public beta (outside France)](https://testflight.apple.com/join/wng8ykQH). Automatic tester notifications were enabled.

Build 26 doubles the toolpath preview file limit from 256 MiB to 512 MiB. Slice directly on the iPad to test the higher limit. The remote Helper still limits all result files combined to 256 MiB. Each preview supports up to three million segments. [Build 26 changes and Pawn testing guide](releases/0.4.2.md#build-26-on-ipad-and-android)

## Local-capable iPad build 0.4.2 (25)

On December 31, 2026, App Store Connect showed **Testing** for build 25 in the existing [Public beta (outside France)](https://testflight.apple.com/join/wng8ykQH) group. Automatic tester notifications were enabled.

Build 25 uses Metal to draw the 3D toolpath preview and optional travel moves. The preview JSON limit has increased from 96 MiB to 256 MiB. Slice a complex model, rotate and zoom at a shallow angle, toggle **Travel moves** and adjust the layer range. Check that closed walls hide infill and that openings and layer cuts reveal it. Physical iPad performance testing is pending. [Build 25 changes and testing guide](releases/0.4.2.md#build-25-on-ipad-and-android)

## Local-capable iPad build 0.4.2 (24)

On December 30, 2026, App Store Connect showed **Testing** for build 24 in the existing [Public beta (outside France)](https://testflight.apple.com/join/wng8ykQH) group. Automatic tester notifications were enabled.

Rotate a curved model at a shallow angle in **Preview → 3D** and check that the infill stays behind closed walls. Lower the upper layer slider to check that the layer cut still reveals the infill. In **Prepare**, drag with two fingers to pan between plates and pinch or spread to zoom around their midpoint. An iPad simulator test of a 288-layer curved model found no off-color pixels in the sampled wall areas across 98 views. Physical iPad testing is pending. [What to test and simulator results](releases/0.4.2.md#build-24-on-ipad-and-android)

## Local-capable iPad build 0.4.2 (23)

On December 30, 2026, App Store Connect showed **Testing** for build 23 in the existing [Public beta (outside France)](https://testflight.apple.com/join/wng8ykQH) group. Automatic tester notifications were enabled.

Build 23 improves rotation in dense 3D previews and closes a gap that could expose infill through the back wall. Local slicing remains the default. You can still use the optional Helper or your own server. [What to test and simulator results](releases/0.4.2.md#build-23-on-ipad-and-android)

## Local-capable iPad build 0.4.2 (22)

On December 30, 2026, App Store Connect showed **Testing** for build 22 in the existing [Public beta (outside France)](https://testflight.apple.com/join/wng8ykQH) group. Automatic tester notifications were enabled. The signed iPadOS 18+ build includes local slicing and the updated 3D preview. [Preview testing instructions](releases/0.4.2.md#build-22-on-ipad-and-android)

## Local-capable iPad build 0.4.2 (21)

On December 29, 2026, App Store Connect showed **Testing** for build 21 in the existing **Public beta (outside France)** group. Automatic tester notifications were enabled. The verified IPA targets iPadOS 18 or later and includes 21 native exports and 1,281 bundled preset files.

Build 21 adds shaded extrusion paths to Preview and restores remembered LAN printer settings after an app restart. Test it by zooming in on a sliced layer, then connecting a LAN printer with **Remember printer** selected and reopening the app. [Public TestFlight group](https://testflight.apple.com/join/wng8ykQH) · [Release notes](releases/0.4.2.md#build-21-on-ipad-and-android).

## Local-capable iPad build 0.4.2 (19)

Build 19 slices on the iPad by default and supports the Helper from **Settings → Slicing server**. Integration tests using this client and Core on an 11-inch iPad Pro (M5) simulator running iPadOS 27 completed first-run printer setup, sliced a 20 mm cube locally, and verified the G-code, packaged print file and layer preview. The simulator also paired with a Helper through Bonjour, sliced remotely, and exercised switching back to on-device slicing with the project open. The signed Apple Distribution IPA passed checks for its signature, entitlements, native exports and bundled profiles. App Store Connect marked the upload complete on December 29, 2026. At verification, no tester group was assigned to build 19. Testing on a physical iPad remains pending. See the [build instructions](../README.md#ipad-with-local-slicing).

## Independent iPad client 0.4.2 (18)

On December 20, 2026, App Store Connect confirmed the upload of build 18 and began processing it. Check the build number in TestFlight before testing. An upload alone does not confirm availability to external testers.

Install [Mobile Slicer Helper](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/desktop-helpers.md) on a computer on your private network. On your iPad choose **Find a computer**, allow local network access and select the computer. Confirm the matching six digits in **Connect iPad** on the computer. Try a 20 mm cube, check the layer preview, and reopen the app to test reconnection. Remove the paired device on the computer and confirm that the old connection no longer works. You can also scan the pairing QR code or choose **Manual server setup** for Docker. Keep credentials and pairing codes out of screenshots.

The signed iPad-only export passed local signature, distribution entitlement, bundle, Bonjour and purpose string checks. The 11-inch and 13-inch iPad simulators exercised discovery, pairing and remote slicing. Testing the permission prompts and QR camera on physical iPads is still pending. The app requires a separate computer or server for slicing.

## Unreleased independent iPad client 0.4.2 (17)

Build 17 uses OpenSSL for local MQTT, FTPS, and camera connections. Bambu account sign-in, linked-printer status, and cloud history have been removed. On a fresh install, check **Bambu Lab LAN** before server setup. Verify the explicit certificate download or offline import. With a compatible local test printer, check **Refresh status** and upload an existing `.gcode` from Files using **Choose .gcode file**. Confirm that the upload does not start a print. Recheck encryption and privacy declarations against the archive chosen for submission. [Printer setup](printer-networking.md) · [Historical build 16 review](independent-ipad-review-16.md).

Use the independent packaging instructions and provide App Review an isolated, running slicing server. Share access privately in review notes. Review the licensing, privacy, entitlements, and encryption declarations for the exact archive under review. [Packaging](../README.md#independent-ipad-build) · [Server setup](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md) · [Licensing](../LICENSING.md).

## Historical local export 0.4.2 (15)

The local Apple Distribution export passed the package and signature checks in [the independent client review](independent-ipad-review.md). No build 15 upload or TestFlight approval is recorded here. Keep the older development archives separate.

## 0.4.2 (14) — development build

[Release notes and test plan](releases/0.4.2.md) cover the updated OrcaSlicer engine, language settings, Advanced settings, secure migration and print review. The 11-inch iPad Pro simulator passed 1,268 integration tests and 33 native tests. Live sign-in was skipped. The 13-inch simulator showed the German first-run setup on a German system. The earlier local archive predates the printer and filament editor changes and the per-filament temperature fix. Rebuild and verify the archive before distributing this update.

## 0.4.1 (13) — 3MF import and editing dialogs

This build fixes the lifetime of volume settings during 3MF import and the handling of text fields when an editing dialog closes.

- **Signed iPad build** — Both the device archive and the signed IPA exported all 11 Flutter entry points. The package targets iPadOS 18 or later.
- **Automated checks** — All 202 Flutter tests passed. Four additional tests on the 11-inch iPad Pro (M5) simulator covered native exports, repeated 3MF imports with distinct modifier settings, recovery after invalid workspace input and cancellation followed by another slice.
- **Physical iPads** — Please open a copy of a project containing a modifier, check both sets of settings and inspect the sliced preview. Try saving and cancelling edits in text and layer range dialogs, then open them again. Please include the iPad model, OS version and printer profile in TestFlight feedback.

## 0.4.0 (12) — iPad preset loading

On December 16, 2026, App Store Connect showed **Testing** for build 12 in **Public beta (outside France)** with automatic tester notifications enabled. [Join on TestFlight](https://testflight.apple.com/join/wng8ykQH). [Issue #4](https://github.com/SvenCarstensen/Mobile-Slicer/issues/4) remains open for confirmation on a physical iPad.

The archive step for build 11 stripped the C entry points loaded by name from Dart. The linker had already included the native code, but `bs_workspace` and the other entry points were missing from the dynamic exports. Runner now preserves the names in `FlutterFFI.exports` during stripping.

- **Archive check** — The verifier rejected both the original build 11 archive and a fresh archive made before the fix. All 11 expected symbols were present in the build 12 archive and the signed IPA.
- **iPad simulator** — `flutter test integration_test/preset_slicing_test.dart -d <simulator-id>` from `app/` tested preset loading, slicing and preview for a 20 mm cube on the Prusa MK3.5 with a 0.4 mm nozzle and Generic PLA, then a 0.6 mm nozzle and Elegoo ASA.
- **Physical devices** — The Android 0.4.0 (11) native library on a Samsung SM-X620 loaded both profiles and produced 100 and 80 print layers respectively. Verification of build 12 on a physical iPad is still pending. No print was sent.

## Recreated App Store Connect Record (`6846671348`) with Unified Bundle ID `de.appcreation.mobileslicer` — December 13, 2026

- **Removed previous record (`6845617682`)**: Removed the earlier `de.appcreation.orcaslicermobile` app record from App Store Connect (retiring the former public TestFlight link `P5bs5kg9`).
- **Registered new Apple App ID**: Created explicit Bundle ID **`de.appcreation.mobileslicer`** in the Apple Developer Portal under **AppCreation GmbH** (`XD4PFLFCHB`).
- **Created fresh App Store Connect record (`6846671348`)**:
  - Name: **Mobile Slicer** · Subtitle: `Local 3D printing preparation`
  - Bundle ID: **`de.appcreation.mobileslicer`** (now unified across both iOS and Android)
  - SKU: **`appcreation-mobile-slicer`**
  - Categories: `Graphics & Design` (Primary), `Utilities` (Secondary)
  - Privacy Policy URL & TestFlight **Test Information** (Beta description, feedback email, marketing/privacy URLs, review contact, review notes) configured.
  - **Build `0.4.0 (11)` uploaded & submitted for External Beta App Review**:
    - Archived (`ARCHIVE SUCCEEDED`), signed with company team `XD4PFLFCHB`, uploaded (`EXPORT SUCCEEDED`), and processed by Apple with the new **Mobile Slicer** app icon.
    - Export Compliance cleared (`Standard cryptographic algorithms`, **France: No**).
    - Assigned to new external group **Public beta (outside France)** and submitted for **External Beta App Review** (verified status: **Waiting for Review**).
    - **Public TestFlight Link enabled**: `https://testflight.apple.com/join/wng8ykQH` (becomes joinable automatically once Apple approves build `0.4.0 (11)`).
- **Original App Icon**: Replaced the previous desktop-inspired icon with an original geometric 3D-printing emblem (`docs/branding/mobile-slicer-icon-v1.png` + `.json`), packaged via `swift scripts/make_icon.swift` for all 15 opaque iOS AppIcon sizes, Android legacy + Adaptive Icon layers, and the Flutter in-app brand badge.

## Build 0.4.0 (10), ANSSI France declaration #36076166, and Public TestFlight Link — December 12–13, 2026

- **Public TestFlight Link (active now):** `https://testflight.apple.com/join/P5bs5kg9`
  - Enabled on external group **Closed beta (outside France)**, currently distributing approved build **0.4.0 (9)**.
- **Official French ANSSI declaration (`#36076166`):**
  - Submitted and **accepted immediately** on December 12, 2026 via `demarche.numerique.gouv.fr` for **Orca Slicer Mobile** (`de.appcreation.orcaslicermobile`).
  - Official *Attestation de déclaration* (`attestation-dossier-36076166.pdf`, retained locally under ignored `Artifacts/anssi-2026-12-12/official-receipt/`) was uploaded to App Store Connect under **App Information → App Encryption Documentation** (`Standard encryption algorithms`, **France: Yes**) on December 13, 2026. Current Apple status: **In Review** (`In Prüfung`).
- **Build `0.4.0 (10)`:**
  - Rebuilt native `Build/iphoneos/libPlateBambu.a` with updated `Core/WorkspaceBridge.cpp` (multi-part/multi-color 3MF import) and `Core/BambuBridge.cpp` (automatic Prime Tower placement), plus all Flutter desktop UI, multi-plate, multi-color, Wi-Fi/Device WebView, Print button, and experimental mixed-nozzle changes.
  - Archived (`ARCHIVE SUCCEEDED`, 133.9 MB), signed with company team `XD4PFLFCHB`, uploaded (`EXPORT SUCCEEDED`) at 21:14 CET on December 12, 2026, and processed by Apple.
  - "What to Test" release notes for build 10 are saved in App Store Connect.
  - Build 10 currently shows **Missing Compliance** while Apple reviews the uploaded ANSSI France attestation (`attestation-dossier-36076166.pdf`). Once Apple approves the encryption document (or if compliance is temporarily cleared without France), assign build 10 to the external group and submit for External Beta App Review.

## Icon update — build 0.4.0 (9)

Build 9 integrated the earlier desktop-inspired icon (replaced on December 13, 2026 by the original **Mobile Slicer** icon in `docs/branding/mobile-slicer-icon-v1.png`). Regenerate all iOS, Android, and Flutter brand icons from the repository root with `swift scripts/make_icon.swift`.

All 15 distinct icon PNGs were verified against the asset catalog for their exact dimensions and RGB format without alpha. The 1024px marketing image and the icon extracted from the archived iPad app were visually checked. The device release build and archive succeeded. Runtime source is unchanged from build 8, whose 73 Flutter tests passed. No new physical-device validation is claimed. Build 9 was signed with the company distribution certificate, passed strict signature verification, and uploaded successfully at 17:05 CET on December 10, 2026 (`EXPORT SUCCEEDED`). Apple completed processing and accepted the external Beta App Review submission on December 10, 2026. The verified group status is **Waiting for Review**. Build 9 is assigned to **Internal validation** and **Closed beta (outside France)**; both have zero testers. Automatic tester notification is off, and no public link is enabled. Approval has not yet been granted. Build 8 was withdrawn from review and detached from both groups for this update; it has zero individual testers. The build 8 state below describes its earlier submission.

### Build 9 testing focus

New in 0.4.0 (9): the approved desktop-inspired Orca app icon. Check the icon on the iPad Home Screen, in Spotlight and Settings after installing the update, then launch the app and reopen an existing project. Slicing, editing and printer functionality are unchanged from build 8. The closed beta remains invitation-only and excludes France.

## Company-account beta identity and first submission — December 10, 2026

The new **Orca Slicer Mobile** record is created in **AppCreation GmbH**:

| Field | Value |
| --- | --- |
| App Store Connect app ID | `6845617682` |
| Bundle ID | `de.appcreation.orcaslicermobile` |
| Apple Developer team | `XD4PFLFCHB` |
| Current candidate | **0.4.0 (9)**; submitted, **Waiting for Review** |
| Platform | iPad only, arm64, iPadOS 18.0+ |
| Access | Closed beta by email invitation; no public signup link |
| Geography | Testers outside France only |

English beta description, feedback address, privacy/source URLs, review notes and business contact details are saved. Review sign-in is not required: preparation, local slicing and preview work without an account or printer. The **Internal validation** group exists with automatic build distribution disabled and zero testers. The external **Closed beta (outside France)** group also exists with zero testers and no public link. Build 8 was initially assigned to both groups and submitted with automatic tester notification disabled. Its accepted export-compliance answers and Waiting for Review state were verified, then it was withdrawn and detached from both groups for the build 9 update. Build 9 has now replaced it in both groups and is waiting for Apple review. No tester invitations or public App Store submission have been sent.

Xcode's **Custom → App Store Connect → Upload** workflow signed build 8 with the existing **Cloud Managed Apple Distribution** certificate for AppCreation GmbH and the matching **iOS Team Store Provisioning Profile: de.appcreation.orcaslicermobile**. The verified upload summary shows team `XD4PFLFCHB`, arm64, version 0.4.0 (8), `beta-reports-active=true` and `get-task-allow=false`. Xcode confirmed **App upload complete: Orca Slicer Mobile 0.4.0 (8) uploaded**. App Store Connect accepted the build, its standard-encryption / no-France answers, and the external Beta App Review submission. The original group status was **Waiting for Review**; build 8 is now **Ready to Submit**, withdrawn in favor of build 9. The exported IPA passes `codesign --verify --deep --strict`; its Info.plist confirms the new bundle ID, iPad-only device family, iPadOS 18.0 minimum and version/build.

Local validation: release build and unsigned archive succeeded; 73 Flutter tests passed. Flutter 3.50.2 / Dart 3.14.2 refreshed SDK-pinned packages and reports existing Material import deprecations. Physical iPad, Pencil and printer validation is still pending. No new feature parity is claimed for build 8.

The new bundle ID creates a separate installation. Export projects from an older app before removing it, then import them into the new one. App-container files and Keychain sessions do not migrate automatically. The maintainer reported removing the old individual-account app; its former build 7 approval does not apply to the company app.

### Closed-beta operating procedure

1. Wait for Apple to approve submitted build 0.4.0 (9). Processing and external review submission are complete.
2. Use the existing external group **Closed beta (outside France)**. Keep its public link off and control build/tester assignments manually.
3. Obtain each tester's email address and confirm that they will test outside France before inviting them. Do not publish email addresses, printer codes or account tokens in GitHub issues.
4. After Apple approves this app's build, start external testing if the build is awaiting manual release, then add only the intended testers. Do not treat old-account approval or store-country settings as TestFlight approval or a geographic installation block.
5. Collect TestFlight screenshots/crash feedback and reproducible reports. Validate actual iPad/Pencil/printer combinations before making compatibility claims.

### Build 8 testing instructions

This free, independent, unofficial closed beta is not offered in France. It uses a new company bundle ID and installs separately from earlier TestFlight apps. Export/import projects if moving from an older installation.

- Check launch and layout on 11-inch and 13-inch Apple-silicon iPads in both orientations.
- Import a small STL/3MF or add a primitive. Test touch and Apple Pencil selection and moving, rotating and scaling single/multiple objects.
- Try painting, modifier volumes, cut-plane handles, pin/dovetail connector placement, and save/reopen.
- Slice locally, rotate the Preview bed, and move both layer-slider handles. The full selected layer interval should remain visible.
- Optionally test a user-owned Bambu printer over LAN: status, supported camera, AMS controls and file transfer. Inspect profiles and toolpaths before printing. Other printer profiles currently support G-code export only.
- Bambu Cloud print upload/start and signing-key import are not included. Optional account login is limited to device information/history.
- Report iPad model/iPadOS, printer/firmware, steps and screenshots through TestFlight or mail@appcreation.de. Do not include access codes, account tokens or private model files.

### Repeating the company upload

Before uploading, run `python3 scripts/verify_ios_archive.py /path/to/MobileSlicer.xcarchive` from the repository root. This checks the arm64 exports in the final, stripped executable. A simulator test or a regular Release build alone misses the archive stripping step that broke preset loading in build 11 (issue #4). When adding a Dart FFI entry point, add its Mach-O name to `app/ios/Runner/FlutterFFI.exports` and rerun `scripts/configure_xcode.rb` to update the linker flags.

Build the release configuration with `flutter build ios --release --no-codesign`, then archive Runner for generic iOS with `CODE_SIGNING_ALLOWED=NO`. Keep archives and distribution logs in ignored `Build/` directories. Open the archive in Xcode Organizer, choose **Distribute App → Custom → App Store Connect → Upload**, select **AppCreation GmbH**, include symbols, disable version/build-number management, leave **TestFlight internal testing only** off, and choose automatic signing. Verify the team, bundle ID and build in the final summary before uploading.

Build 9 also verified a repeatable command-line upload using the existing Xcode account and cloud-managed company certificate. Set `method=app-store-connect`, `destination=upload`, `signingStyle=automatic`, `teamID=XD4PFLFCHB`, `manageAppVersionAndBuildNumber=false`, `testFlightInternalTestingOnly=false`, and `uploadSymbols=true` in the export options, then run:

```sh
xcodebuild -exportArchive \
  -archivePath Build/app-store/0.4.0-9/OrcaSlicerMobile.xcarchive \
  -exportOptionsPlist Build/app-store/0.4.0-9/ExportOptions-upload.plist \
  -exportPath Build/app-store/0.4.0-9/Uploaded \
  -allowProvisioningUpdates
```

The explicit export `teamID` resolves the unsigned archive's missing signing-team metadata. Upload logs and the signed IPA are retained under the ignored build directory. Use a new build number and matching paths for subsequent uploads.

The default Organizer shortcut rejects an unsigned archive without team metadata; the Custom workflow allows explicit team selection and uses Apple's existing cloud-managed distribution certificate. Do not substitute the individual-account certificate or export its key. The historical manual-signing recipe below applies only when a valid matching local distribution identity/profile is available.

## Historical individual-account release

The remaining sections describe the December 5 upload under `de.appcreation.orcamobile`. Build 7 was observed as approved on December 10 before migration. Builds 6 and 7 were detached from all test groups, with zero individual testers. They must not be redistributed for the company migration.

## Release identity

- App: **Orca Slicer Mobile**
- Bundle ID: `de.appcreation.orcamobile`
- App Store Connect app ID: `6843335778`
- Uploaded Orca tester build: **0.4.0 (7)**
- Platform: iPad only, iPadOS 18.0 or later, arm64; testing targets are Apple-silicon 11-inch and 13-inch iPads.
- Price intention: free. Android is planned, not part of this build.

The former Apple app record (`6842894550`, `de.appcreation.bambustudioipad`) was removed on December 5, 2026. Its Bambu-based 0.3.0 (5) upload and review state are historical. The new **Orca Slicer Mobile** record uses its own bundle identifier and the **Orca Slicer Mobile TestFlight 2026** App Store provisioning profile. This is a separate installation and does not inherit the previous app's data or review approval.

Build **0.4.0 (7)** was archived, signed and uploaded successfully on December 5, 2026 at 20:17 CET. It removes Bambu Cloud print upload/start and signing credentials. Apple processing is complete and the replacement build was submitted for external Beta App Review on December 5, 2026. Its initial status was **Waiting for Review**; approval was subsequently observed on December 10 before distribution was stopped. The English beta description and review notes are saved and describe the removal. The superseded build **0.4.0 (6)** was removed from both tester groups and withdrawn from Beta App Review; it has no assigned groups or individual testers.

Standard encryption outside Apple's operating system remains in the binary for LAN, camera and account connections. Build 7 has saved, accepted export-compliance answers for standard encryption outside Apple’s operating system and **No** distribution in France. Review sign-in is marked not required because local preparation, slicing and preview need no account.

For this beta, invite only testers outside France and confirm eligibility before adding them. The export-compliance answer records the distribution scope; it is not evidence that TestFlight applies a geographic installation block. Keep invitations controlled and do not publish an unrestricted signup link. No ANSSI declaration has been filed. Reassess the French requirements before expanding testing to France.

## Build 7 update

Build **0.4.0 (7)** removes Bambu Cloud upload/start and signing-key import. Account sign-in, status, history and LAN printing remain. Validation passes: 73 Flutter tests, static analysis, eight focused simulator integration tests (one interactive-login test intentionally skipped), and a native Keychain cleanup test. Simulator and device networking libraries rebuild without the cloud-print/signing objects. The replacement TestFlight archive is signed and uploaded. Build 6 has been withdrawn; its review does not apply to build 7.

## Historical beta description for build 7

Mobile Slicer is a free, independent, unofficial iPad slicer project. It is not made by, affiliated with, or endorsed by OrcaSlicer or Bambu Lab.

This first beta brings model preparation, local slicing, and 3D toolpath preview to the iPad without a desktop companion. It includes touch and Apple Pencil controls, move/rotate/scale handles, painting, modifier volumes, cut tools and connectors, multiple plates, and a two-handle layer preview. Optional LAN printer controls, camera streams, AMS tools, and Bambu account features are under active development.

This is an early development snapshot, not complete desktop feature parity. Validation so far is automated and simulator-based; real iPad, Apple Pencil, printer, AMS, and firmware combinations need testing. Bambu Cloud print upload and start have been removed; print transfer uses LAN. Android is planned for later. Source code and known limitations are available on GitHub.

## What to test

This beta is not available to testers in France. The saved export-compliance answers and build-specific testing instructions record this scope.

1. Launch on an 11-inch or 13-inch Apple-silicon iPad and check layout in both orientations.
2. Import a small STL or 3MF, or add a primitive. Move, rotate, and scale models with touch and Apple Pencil, including multiple selections.
3. Try painting, modifier volumes, cut-plane handles, and connector placement. Save and reopen a project.
4. Slice a small model locally. Rotate the Preview bed and adjust both layer-slider handles; only layers within the interval should be visible.
5. If you own a supported printer, optionally test LAN connection, status, camera, AMS controls, and file transfer. Check printer/material/profile settings and inspect the preview before starting a physical print. Physical-device compatibility has not yet been validated.
6. Report the iPad model, iPadOS version, printer and firmware if relevant, reproduction steps, and a screenshot. Do not include account tokens or printer access codes.

Feedback: mail@appcreation.de. Use TestFlight feedback or a GitHub issue for non-sensitive reports.

## Historical review notes for build 7

No account or printer is required for the core app. Open Prepare, use Add primitive to add a cube (or import an STL), then Slice plate and open Preview. Rotate the bed and use the two layer handles. Project import/export uses the system file picker/share sheet. Device and cloud features are optional and require the reviewer's own compatible printer or Bambu account; no shared account is supplied. Bambu Cloud printing is not included; printer upload and start use LAN. No desktop application or external executable download is required for local slicing.

## Release preparation

Build the native `iphoneos` dependencies, engine, and networking libraries using the repository build scripts, then package `Build/iphoneos/libPlateBambu.a`. Run `scripts/configure_xcode.rb --link-engine` with the project's Ruby gems, and `flutter build ios --release --no-codesign` from `app` to generate the Flutter release configuration.

Archive `Runner` from `app/ios/Runner.xcworkspace` for `generic/platform=iOS` with the distribution identity and matching App Store profile installed locally. Export with `method=app-store-connect`, the signing team and profile, `manageAppVersionAndBuildNumber=false`, and `testFlightInternalTestingOnly=false` so the build remains eligible for external testing. Keep credentials, profiles, archives, IPA files, and distribution logs outside Git under `Build/testflight/`.

From the repository root, after generating the Flutter release configuration:

```sh
xcodebuild -workspace app/ios/Runner.xcworkspace -scheme Runner \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath Build/testflight/0.4.0-7/OrcaSlicerMobile.xcarchive archive \
  BAMBU_SIGNING_TEAM=YOUR_TEAM_ID \
  BAMBU_PROVISIONING_PROFILE='Your App Store profile name'
```

The `BAMBU_` build settings apply only to Runner. Do not pass a global `PROVISIONING_PROFILE_SPECIFIER`: Swift package resource bundles do not accept provisioning profiles. The repository does not contain an Apple signing certificate or private key.

The app privacy manifest declares file metadata access for app-container and user-selected files, elapsed-time measurements for local processing/network timers, and disk-space checks before writing temporary files (`Model::get_backup_path`). Flutter and plugins supply their own manifests. See [privacy information](privacy.md). Encryption uses standard TLS and authentication code, including bundled OpenSSL, so export compliance must be answered for the actual binary; it must not be described as using only operating-system encryption. No blanket encryption exemption is hard-coded into Info.plist.

## Verification

The new app record, App Store provisioning profile, archive signature and bundle/version are verified. The release is iPad-only, arm64, iPadOS 18.0+, version 0.4.0 (7), and uses `lib/main.dart` without integration-test defines. Xcode reports `ARCHIVE SUCCEEDED` and `EXPORT SUCCEEDED` for the upload. Source commit: `10d807c0b8f9ed3621ca7662e63ac9f1b3fcf1de`. The device archive contains no former cloud-print certificate-install, PEM import or signing implementation.

The build 6 migration passed 79 Flutter unit/widget tests, static analysis, all 1,209 native machine-profile slicing checks, 19 UIKit/Metal tests, seven Bambu archive/checksum checks and 130 standalone cloud protocol/crypto checks. Existing editing, project, device and camera regressions pass after adapting tilted-object test fixtures to Orca's support requirements. Real devices and printers remain untested. Historical 0.3.0 (5) review results do not transfer to the new app.

Build 7 was originally assigned to **Internal validation** and **Early testers (outside France)**, both with zero testers. Both assignments were removed on December 10, 2026. Build 6 remains unassigned and was withdrawn from review. No testers have been invited through these updates. The existing individual-account builds should not be redistributed as part of the company-account migration.
