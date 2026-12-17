# App Store release preparation

Independent, unofficial project. Not affiliated with or endorsed by OrcaSlicer or Bambu Lab.

Prepared on December 10, 2026. This document distinguishes prepared assets from verified App Store Connect changes. No public release or App Review submission has been performed.

## Company-account identity

| Field | Value |
| --- | --- |
| Developer organization | AppCreation GmbH |
| Apple Developer team | `XD4PFLFCHB` |
| App Store Connect app ID | `6846671348` (recreated December 13, 2026; replaces removed `6845617682`) |
| Product name | Mobile Slicer |
| iOS bundle ID | `de.appcreation.mobileslicer` |
| Android application ID | `de.appcreation.mobileslicer` |
| SKU | `appcreation-mobile-slicer` |
| Latest version/build | `0.4.0 (11)` uploaded to `6846671348`, submitted for External Beta App Review (*Waiting for Review*); public link `https://testflight.apple.com/join/wng8ykQH` enabled |
| Platform | iPad, arm64, iPadOS 18.0 or later |
| Primary language | English (U.S.) |
| Intended price | Free; public-store pricing is not configured yet |
| Release control | Manual release after approval |
| France | Excluded until the encryption documentation is resolved |

The new bundle ID is registered in the company account. The user explicitly approved this new identifier. The previous individual-account app used `de.appcreation.orcamobile` and app record `6843335778`. Both old builds were detached from all test groups and individual testers. Build 7 was observed as approved for TestFlight on December 10, 2026; this approval does not apply to a new company-account upload. The maintainer subsequently reported deleting the old app record.

On December 13, 2026, the earlier company app record (`6845617682`, `de.appcreation.orcaslicermobile`) was removed from App Store Connect and replaced with a clean **Mobile Slicer** app record (**`6846671348`**, Bundle ID **`de.appcreation.mobileslicer`**, SKU **`appcreation-mobile-slicer`**) under **AppCreation GmbH** (`XD4PFLFCHB`). App Information (name, subtitle, categories), Privacy Policy URL, and TestFlight Test Information were configured on `6846671348`. See [TestFlight preparation](testflight.md) for current build status.

Public-store drafts saved: version 0.4.0, English description/promotional text/keywords/links, subtitle, Graphics & Design / Utilities categories, age rating 4+, and manual release. Draft availability covers 173 countries/regions, excluding France and mainland China; automatic availability in new territories is disabled. This store territory setting does not enforce TestFlight eligibility. Screenshots, free pricing, final privacy disclosures and public review contact details still need completion before a later public submission.

Changing the bundle ID creates a separate installation. Existing app-container data and Keychain entries are not migrated automatically. Users should export projects from the previous app and import them into the new one.

## English store metadata

### Subtitle

Local 3D printing preparation

### Promotional text

Prepare models, slice locally and inspect 3D toolpaths on your iPad. A free, independent project based on OrcaSlicer, with optional Bambu printer connections over LAN.

### Description

Mobile Slicer is a free, independent iPad app for preparing 3D prints. It is not an official OrcaSlicer or Bambu Lab product and is not affiliated with or endorsed by either.

Prepare models, slice locally and inspect toolpaths without a desktop companion or a slicing server. The interface is designed for touch and Apple Pencil on 11-inch and 13-inch Apple Silicon iPads.

PREPARE YOUR MODELS
Import models and work with multiple objects and plates. Move, rotate and scale selections with handles directly in the 3D view. Use painting, modifier volumes, cut planes and connectors, then save your project as a 3MF file.

SLICE AND PREVIEW ON IPAD
Choose printer, filament and process presets based on OrcaSlicer. Generate G-code locally and inspect the result in a rotatable 3D preview. Two layer handles let you display a selected range of layers.

CONNECT TO YOUR PRINTER
For compatible Bambu Lab printers, optional LAN features use Open Bamboo Networking for printer status, file transfer, print control, supported cameras and AMS tools. These features depend on the printer, firmware and network settings. Other printer families use G-code export; direct upload to their printer hosts is not included.

LOCAL WORK, OPTIONAL ACCOUNT
Model editing, slicing and preview work without a cloud account. Optional Bambu account features provide linked-printer information and print history. Bambu Cloud print upload and print start are not included.

This initial release does not provide complete desktop feature parity. Printer presets are not a guarantee of compatibility with every hardware and firmware combination. Always review the selected printer and material settings and inspect the toolpath before printing.

Requires iPadOS 18 or later. The 0.4.2 interface supports English, German, French and Spanish. Source code, documentation and known limitations are available through the support link.

### Keywords

3d,printing,slicer,gcode,stl,3mf,filament,toolpath,model,printer,offline,prepare

### Links and copyright

- Support URL: https://github.com/SvenCarstensen/Mobile-Slicer/issues
- Marketing URL: https://github.com/SvenCarstensen/Mobile-Slicer
- Privacy policy URL: https://github.com/SvenCarstensen/Mobile-Slicer/blob/main/docs/privacy.md
- Copyright: 2026 AppCreation GmbH and open-source contributors
- Suggested primary category: Graphics & Design
- Suggested secondary category: Utilities

## Review information

Contact: Sven Carstensen, mail@appcreation.de. The business phone published in the [company imprint](https://www.appcreation.de/#impressum) was used for the saved Beta App Review contact.

No account or printer is required to review the core workflow. In Prepare, add a primitive cube or import an STL, slice the plate and open Preview. Rotate the bed and adjust both layer handles. Project import and export use the iPadOS file picker and share sheet. No desktop companion or executable download is required.

Optional printer features communicate with user-owned Bambu Lab printers over the local network using Open Bamboo Networking (MQTT over TLS, FTPS and supported camera protocols). They require a compatible printer, its serial number/IP address and LAN access code. Other printer families use G-code export. Optional Bambu account login is for linked-device information and history; the app does not create its own user accounts. Cloud print upload/start and private-key import have been removed.

The source is available at https://github.com/SvenCarstensen/Mobile-Slicer. Open-source notices are included in the app. Do not claim permission to use third-party trademarks beyond the actual evidence available.

## Screenshots

Use the six original English app captures in `docs/images/01-prepare.png` through `06-delta-bed.png`. They are 2752 × 2064 landscape captures from the 13-inch iPad Pro (M5) Simulator. They are genuine UI captures; the disconnected device screen does not demonstrate a physical printer connection. Screenshot dimensions were checked on December 10, 2026. Verify Apple accepts them in the current upload interface.

## Local build verification

- `flutter build ios --release --no-codesign` succeeded for `de.appcreation.orcaslicermobile`, version 0.4.0 (8), producing a 131.9 MB app.
- All 73 Flutter unit/widget tests passed on Flutter 3.50.2 / Dart 3.14.2. Static analysis reports deprecation notices for the existing Flutter Material imports with this newer SDK. The SDK refreshed its pinned transitive packages and added generated-directory analyzer exclusions; these changes are included in the working tree.
- Unsigned archive creation succeeded. The prepared archive is `Build/app-store/0.4.0-8/OrcaSlicerMobile-Company.xcarchive`; its bundle ID, version, build and arm64 architecture were verified. It is not a distributable, signed IPA.
- The company portal has an existing cloud-managed Distribution certificate expiring December 9, 2027, and this Mac has a company-team Development identity. The separate individual-team Distribution identity must not be used for this app.
- Automatic development signing could not create a profile because the company team has no registered iOS devices. The standard Organizer path also rejected the unsigned archive's empty team metadata. The **Custom → App Store Connect → Upload** workflow resolved this by allowing explicit selection of **AppCreation GmbH**, followed by automatic signing. Its upload summary verified the existing cloud-managed Apple Distribution certificate, the matching iOS Team Store profile, team `XD4PFLFCHB`, version 0.4.0 (8), and `get-task-allow=false`. No certificate was revoked and no signing private key was exported. Upload completed successfully, the exported IPA passes strict signature verification, and the build is submitted for external Beta App Review with status **Waiting for Review**. See the TestFlight guide for invitation controls.
- Store subtitle, promotional text, description and keywords were checked against their respective 30/170/4000/100-character limits.

## Privacy-label preparation

The optional account login is embedded in a WKWebView and limited to the Bambu sign-in flow. Apple states that data collected via web traffic must be declared unless the app enables open-web browsing. Consequently, do not select a blanket "Data Not Collected" label solely because AppCreation has no server. Complete the label against the Bambu sign-in/account flow and its current data practices before submission. Local-only models and direct printer traffic should be considered separately. No final privacy label has been saved or published for the new app.

Reference: [Apple App Privacy Details](https://developer.apple.com/app-store/app-privacy-details/).

## Remaining release checks

- Complete free pricing, screenshots, privacy disclosures and public review information before a later public release. The app record and the store drafts listed above are already saved.
- Await Beta App Review approval for submitted build 9, then invite eligible testers and collect physical-device feedback. No public release submission is intended in this task.
- Select a verified build only when a public release is explicitly requested later.
- Preserve the accepted build 8 export-compliance answers: standard encryption beyond Apple's operating system and no distribution in France. Reassess for future binaries or territory changes. No ANSSI approval exists.
- Confirm the App Privacy questionnaire against the optional Bambu account data flows. Local-only models and direct LAN communication must not be conflated with third-party cloud account processing.
- Validate on physical iPad/Apple Pencil and printer hardware before a public-release decision. Existing validation is automated and simulator-based.
- Review any Apple-requested hardware demonstration or third-party rights material. Do not substitute simulator captures for a requested physical-device demonstration.

## Apple references

- [App transfer criteria](https://developer.apple.com/help/app-store-connect/transfer-an-app/app-transfer-criteria/): a transfer requires a version previously released to the App Store; the old TestFlight-only record does not qualify.
- [Remove an app](https://developer.apple.com/help/app-store-connect/create-an-app-record/remove-an-app/): an uploaded bundle ID cannot be reused for a new app record.
- [Screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
- [Provide information for a complete review](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review)
