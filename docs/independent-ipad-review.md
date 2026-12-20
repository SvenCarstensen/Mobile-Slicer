# Independent iPad client review

**Mobile Slicer 0.4.2 (15) · 17 December 2026 · Local Apple Distribution export**

The signed iPad package passed the checks below. The previous findings for inherited setting text, plugin code, starter profiles and the Flutter test plugin were absent. This review covers the local build of the independent client only. Community builds include different components. No upload, TestFlight review or App Store approval took place during this review.

## Package identity

| Property | Verified result |
| --- | --- |
| Bundle | `de.appcreation.mobileslicer`, arm64, iPad only |
| Local archive | `MobileSlicer-Store.xcarchive`, archived without signing, signed on local export |
| Distribution IPA | `Mobile Slicer.ipa`, 10,530,106 bytes |
| IPA SHA-256 | `45024b3448d358692476b79d440996b9e658a1abeb77304349f5bd52ec93a053` |
| Signing | Apple Distribution, expected company team and application identifier, strict signature verification, `beta-reports-active=true` and `get-task-allow=false` |
| Source baseline | Uncommitted changes based on `55cafbe`. The hash above identifies this specific export. |
| Upstream references | OrcaSlicer `74449c73`, Bambu Studio `cf1945fd` and Open Bamboo Networking `7292dc23` |

Keep build 14 separate. Older local archives with that number include a local slicer and native printer integration. Only the new distribution IPA was verified as a signed export.

## Results

| Check | Result |
| --- | --- |
| Previously identified settings | The previous device binary contained all 35 English keys and all 105 translations. The new simulator, device, archive and signed export each contained zero exact matches in the Dart program. The check tried UTF-8, Latin-1 where representable and UTF-16LE. |
| Other desktop text | The signed Dart binary contained none of the tested long source strings from OrcaSlicer (17,243), Bambu Studio (9,874) or Open Bamboo Networking (826). These counts are per project and can overlap. The earlier device binary matched eight OrcaSlicer and four Bambu Studio strings. |
| Printer catalog | No full preset name from the 1,209-machine catalog matched the signed Dart program. The independent build has empty printer and portable-field tables and a digest of the allowed identifiers. |
| Executables | The four Mach-O files in the IPA are the app, Flutter, Dart application code and Objective-C support. No native `_bs_*` exports, local engine, Open Bamboo Networking, login controller, printer camera bridge, old certificate assets or integration-test plugin were detected. The generated registry lists file selection and sharing. |
| Project assets | The Flutter project assets are the Mobile Slicer badge, MIT notice and Material Icons notice. No upstream preset, icon pack, localization catalog or printer certificate was bundled. No AGPL license text appeared in the decompressed Flutter notices. |
| Source and images | Compared 75 staged source files with 7,589 source files in the three upstream checkouts and project Core. There were no identical whole files or matching sampled code sequences. The 19 staged PNG paths represent 15 distinct images. Their Git blob IDs did not match files in any of the three upstream Git trees. |

The code comparison removed comments and quoted literals and compared contiguous sequences of 32 tokens with at least 13 different tokens and 85 token characters. The additional text check considered individual double-quoted literals with a space, at least 36 characters and up to 8,192 source bytes. These heuristics can miss edits, split strings, translations across programming languages and material outside the checked revisions. Image equality cannot establish the provenance of redrawn artwork.

## What remains and why

- **Client text and controls.** Nineteen setting IDs now select independently written labels and help in English, German, French and Spanish. The iPad toolbar groups 25 commands by task and uses 44-point targets. Product names, credits, the `p1s` compatibility ID, profile fields, 3MF paths and multi-material behavior remain. The 3D viewport's camera control is unrelated to a printer video feed. One native migration can delete obsolete Keychain records. It cannot authenticate or start a cloud print.
- **Project interface.** The client and `Core/WorkspaceBridge.cpp` share 31 long diagnostic strings for the project's model, geometry and file limits. The binary also matches a partial package-error message from `Core/BambuBridge.cpp`. These messages support error recognition and translation. None of these exact matches was attributed to the three upstream projects by this scan. This distinction does not establish permission to relicense prior contributions.
- **Dependencies.** The resolved production dependency graph contains 74 packages including transitive and other-platform packages. A license-file screen identified 63 BSD-style, seven MIT-style and four Apache 2.0 texts. Two Flutter packages use the SDK root license. This is a package-level screen, not an inventory of every component of the engine runtime. The app includes the Flutter notices, Cupertino notice and [Material Icons attribution](../app/assets/licenses/MaterialIcons.txt). The latter records subsetting and includes both Flutter's accompanying CC BY 4.0 text and the Apache 2.0 terms in [Google's icon repository](https://github.com/google/material-design-icons#license).
- **Server data.** The user's server supplies the catalog, profile values, settings and translations. The checked service supplied 1,201 OrcaSlicer machine entries and eight Bambu Studio additions, 3,313 process entries, 8,005 filament entries, 1,261 setting identifiers and 9,518 translations in each of German, French and Spanish. The catalog, source metadata, field list and three dictionaries matched local inputs. An unauthenticated `GET /v1/source` returned the service's source archive. Nine sampled files matched, including upstream licenses, the server license, implementation and build inputs. The app displays this address in server settings. Review the [server source offer](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md#protocol-and-source) for each deployment.

## Tests and checks before publishing

The shared app passed 280 Flutter tests. The independent build passed the packaging tests and the Dart analyzer reported no warnings or errors. There were deprecation notices. Both 11-inch and 13-inch iPad Pro M5 simulators passed setup, remote slicing and print-host tests with a disposable Docker server. The tests covered the first-run catalog, toolbar, 20 mm cube, G-code, layer preview data, 3MF packaging, project save and reimport, invalid credentials and changed-file or destination rejection. Print-host transfers used a recording test double. A separate build without the test plugin displayed the server setup screen on both simulators. Physical iPads, printers and a production HTTPS deployment were outside this run.

Recheck each candidate using the [independent build instructions](../README.md#independent-ipad-build). The continuous packaging checks cover the 35 English fingerprints, excluded binary markers, asset allowlist, native symbols and signed distribution entitlements. The wider source, translation and dependency comparisons describe this review.

Git history shows one author identity for the app, Core and scripts. That evidence does not establish chain of title. Before distribution, confirm rights to prior contributions, shared messages, artwork, remaining dependencies and the data supplied at runtime. The [license boundaries](../LICENSING.md) limit the MIT grant to work the project can license. Technical separation alone cannot establish legal independence or guarantee acceptance under [Apple's App Review Guidelines, section 5.2](https://developer.apple.com/app-store/review/guidelines/#intellectual-property).
