# Mobile Slicer licensing

Mobile Slicer is an independent project. The [root MIT license](LICENSE) covers original client code and client build tools that the project has the right to license. Historical grants remain in effect. Third-party components retain their own licenses.

| Component | Terms |
| --- | --- |
| Independently authored client code in `app/` for which the project holds the necessary rights | [MIT](app/LICENSE), subject to the [client notice](app/NOTICE.md) |
| [Mobile Slicer Core](https://github.com/SvenCarstensen/Mobile-Slicer-Core), containing the engine, Docker service, helper, upstream integrations and their build tools | [AGPL-3.0-only](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/LICENSE) for project-owned contributions |
| OrcaSlicer, Bambu Studio, upstream artwork, translations, profiles, generated data and incorporated or adapted third-party material | Their respective upstream licenses and notices, including AGPL terms where applicable |
| Flutter, plugins, platform tooling, fonts and other dependencies | Their own licenses, independently of the project license |

The [client rights record](docs/client-rights.md) documents the project owner’s confirmation covering earlier original app and Core contributions reused in the client.

Independently authored client source emitted by the `scripts/stage_*.py` templates is included in the client grant. The original client packaging tools in this repository share the MIT grant. The MIT grant covers only work that the project can license on those terms. It does not relicense third-party work or revoke any previous AGPL grants. Preserve copyright, permission and third-party notices when redistributing.

## Distribution boundaries

- **Independent iPad client.** Build with `python3 scripts/build_store_client.py --independent --device`. The staging step excludes the native engine, Open Bamboo Networking, the generated desktop printer table and setting-name list, upstream profile collections, desktop artwork and upstream localization assets. The app talks to a user-selected HTTP service. Printer profiles and translated slicer data are received at runtime. The app verifies the catalog of permitted field names against a SHA-256 digest before accepting any of its identifiers. The app includes the client MIT notice, Flutter notices and [Google Material Icons attribution](app/assets/licenses/MaterialIcons.txt). Use the staged iPad build to keep Android inputs out of the app.
- **Printer connectivity.** The [client implementation](docs/printer-networking.md) uses [OpenSSL and public printer trust anchors](app/assets/licenses/PrinterTLS.txt). Bambu account services are removed from both platforms. The independent iPad build verifies public printer roots supplied at setup and includes only their fingerprints. Local-capable iPad and Android builds include the public roots. Review their redistribution terms separately. Both configurations use the project’s own LAN client.
- **Local-capable iPad and Android distribution.** Both packages bundle the Orca engine and upstream profiles. Distribute the combined iPad app or Android APK with the matching client and [pinned Core](scripts/core_revision.txt) source, notices and build instructions under the applicable AGPL terms. These packages are outside the MIT-only configuration. Review AGPL and other applicable licenses for each combined distribution. Selecting remote mode at runtime does not change the license obligations of an existing package.
- **Self-hosted service.** Each Helper or Docker server exposes its source archive at `/v1/source`. Keep source, build files and dependency notices aligned with the running version, and make the offer accessible at no charge to remote users. Read the [server guide](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md) and [AGPL section 13](https://www.gnu.org/licenses/agpl-3.0.html#section13).

## Before distribution

See the [signed build 17 review](docs/independent-ipad-review-17.md), [build 16 baseline](docs/independent-ipad-review-16.md) and [original build 15 review](docs/independent-ipad-review.md).

Check authorship and permissions for any inherited code, UI, assets and generated interfaces, including the list of machine setting identifiers. Review the build's actual dependency licenses, network data and notices. A packaging check cannot establish ownership, determine whether works are legally independent, or guarantee acceptance under [Apple's App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/#intellectual-property).

OrcaSlicer, Bambu Lab and other product names belong to their respective owners. These licenses grant no trademark rights.
