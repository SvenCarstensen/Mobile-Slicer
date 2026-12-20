# Mobile Slicer for iPad · Signed build 17 review

**17 December 2026 · 0.4.2 (17) · Independent iPad client · Local distribution export**

The review found no identifiable third-party AGPL engine, networking library, desktop asset pack or bundled printer catalog in the signed IPA. Five references to AGPL in the Dart executable describe the separate server. The table below records where they occur. This assessment applies only to the file with the hash below. No upload to Apple was performed.

## Package identity

| Property | Result |
| --- | --- |
| Local file | `Artifacts/independent-ipad-0.4.2-17/exported/Mobile Slicer.ipa` |
| Size | 12,893,400 bytes |
| IPA SHA-256 | `7d7c3a44f0c0b9f65ab1490806a4e7e91a52016ad79f7ec6d9e95a8ecd5ae29e` |
| Platform | `de.appcreation.mobileslicer`, iPhoneOS, arm64, device family 2 |
| Signature | Apple Distribution, strict recursive verification passed. Embedded profile permits beta reporting and disables debugging. No provisioned device list or all-device entitlement. |
| Source state | Working tree with changes on top of `55cafbeb853bea6bf17f649779f6b7fbb25e18fe`. The base commit alone does not reproduce this build. |
| Runner SHA-256 | `fd8b6aa71cfe0893ebd4cba7222c8f31a136adba96aa36d21a5f0959a2c0c36f` |
| Dart AOT SHA-256 | `b0c65e471f6e3ffaa50d805793cc23fde00f84aec512d2d4d376d8537442e873` |

Recheck a preserved export with the [independent build tools](../scripts/build_store_client.py) from the same source revision. Keep the local `review/` inventories and SHA-256 file alongside the export. A rebuild or a package processed by Apple needs its own assessment.

```sh
python3 -B scripts/build_store_client.py --verify-ipa "Artifacts/independent-ipad-0.4.2-17/exported/Mobile Slicer.ipa"
shasum -a 256 "Artifacts/independent-ipad-0.4.2-17/exported/Mobile Slicer.ipa"
```

## Findings in the signed export

| Check | Evidence |
| --- | --- |
| Package content | The ZIP contained 103 entries. The app held 72 files, including four Mach-O executables for the runner, Flutter, Dart application and Objective-C support. Native symbols and package contents showed no legacy slicer or Open Bamboo Networking bridge. All required printer TLS exports were present. |
| AGPL references | One Info label identifies Mobile Slicer under MIT and the OrcaSlicer server under AGPL-3.0. Four labels link to server source in English, German, French and Spanish. The marker check permits only the exact dual attribution for the versioned identifier. Other AGPL-3.0 markers still fail verification. The Dart identifier `_bs_rule` belongs to the `intl` plural rules. No corresponding native bridge symbol was present. |
| Project assets | One badge and four notices for the client, Material Icons, OpenSSL and [Unicode](https://www.unicode.org/license.txt). The Unicode notice matched SHA-256 `f5062c9a188d81dfe66b56db4182dcf9e4b17c0d9b0d311a8e20b3a1b075c443`. No upstream preset, icon pack, desktop translation bundle or printer certificate file was present. |
| Dependencies | The release dependency graph reached 74 packages including platform alternatives. The license-file screen identified 63 BSD-style texts, seven MIT-style texts and four Apache 2.0 texts. The expanded Flutter notices contain no AGPL or Affero text. GPLv2 mentions in the LLVM exception were reviewed separately. The [native LAN adapter](../app/native/printer_tls.c) uses OpenSSL with a [bundled notice](../app/assets/licenses/PrinterTLS.txt). |
| Printer access | No Bambu cloud login implementation or account endpoint was identified. None of the five certificates in the pinned public reference file matched binary DER or Base64 data in the IPA. The independent iPad app lets users fetch or import public trust anchors and checks three fingerprints on use. See [setup, restrictions and coverage](printer-networking.md). |
| Server inputs | No exact match for any of the 1,209 full printer/nozzle catalog names or the 140 previously packaged setting strings in four languages. The older build 14 control matched all 140. The independent build gets catalogs and settings from the user's server. |

## Follow-up to build 16

- The [rights record](client-rights.md) documents the project owner's confirmation for original app and Core contributions reused in the client. Of 93 selected input paths, 30 matched the Git base, 42 changed and 21 were new at those paths. All 93 reviewed hashes matched the release staging tree or its native adapter input. The [MIT grant](../app/LICENSE) covers eligible original work. Existing third-party licenses and earlier grants remain in effect. See [license boundaries](../LICENSING.md).
- The AMS validation and diagnostics, setting explanations, navigation, palette and plate controls changed since the [previous review](independent-ipad-review-16.md). All eleven earlier AMS blocking labels were detectable in the old binary and none were detected here. Of 65 old project networking messages and 43 Core strings, the control contained 38 and 32 respectively. This export matched zero in both groups.
- The source check compared the selected files against 3,540 Bambu Studio files at `cf1945fd`, 3,820 OrcaSlicer files at `74449c73`, 209 Open Bamboo Networking files at `7292dc23` and 12 local Core files. It found no identical files, matching sampled literals or qualifying runs of 32 consecutive tokens. Runs required at least 13 distinct tokens and 85 token characters after excluding comments and literals. None of 15 unique images across 19 PNG paths matched vendor Git blobs.
- The compiled-text comparison sampled space-containing literals of at least 36 characters from those vendor sources. It found no matches among 9,874 Bambu Studio, 17,243 OrcaSlicer or 826 Open Bamboo Networking candidates. The comparison covered UTF-8, Latin-1 where representable and UTF-16LE. Short, translated, transformed or independently reformulated material can evade matching.

## Runtime and distribution boundaries

The user-selected [Docker server](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md) runs OrcaSlicer 2.5.4 and serves upstream data with its own license requirements. The client exposes the source address in **Settings → Slicing server**. An unauthenticated request to `/v1/source` on the locally built image returned a 113,608,858-byte archive with 21,625 files, including the editable upstream profile and translation inputs. Its SHA-256 was `b088bdbe934e80238d0e52f1ff8e8bfef9892f89f36594f17ffb026f156770a8`. Ten sampled source and build inputs matched the checkout. Regeneration covered 1,286 app JSON files plus the field list and filament table. Each operator must maintain the source offer for their exact deployment under the [AGPL](https://www.gnu.org/licenses/agpl-3.0.html#section13).

The simulator and emulator tests used separate test builds and synthetic printer peers. The iPad suite exercised LAN uploads without print start, time-lapse retrieval, both video transports, connection setup, HTTP print hosts, secure settings and a 20 mm cube on the local server. Android exercised the LAN transfers, camera and removal of retired account data. A physical printer, real AMS heating, on-printer playback or print start, and deployment on a physical iPad remain unverified.

These technical checks do not establish authorship, legal independence, permission to use every third-party service or App Store acceptance. Retain the rights documentation, review the data delivered at runtime, and check [Apple's intellectual property guidelines](https://developer.apple.com/app-store/review/guidelines/#intellectual-property) and [program terms](https://developer.apple.com/support/terms/apple-developer-program-license-agreement/) before distribution. The community Android and iPad packages have different contents and require separate review.
