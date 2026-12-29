# Mobile Slicer client

The [MIT license](LICENSE) applies to independently authored Mobile Slicer client source for which the project has the necessary rights, including the Flutter interface and its original platform adapters. Include the MIT notice with copies or substantial portions of that software.

Third-party code, derived works, artwork, printer and material presets, localization data, generated upstream content, fonts and dependency licenses are excluded from this grant. Consult their respective licenses and the [distribution guide](../LICENSING.md). The AGPL server and any community package that incorporates the native AGPL components are outside the MIT-only client configuration.

The standard iPad build and Android APK include the native engine, bundled presets and their notices. The optional `--independent` iPad packaging mode produces the remote-only client. A change to a license file or a runtime setting alone does not remove bundled dependencies.

The independent client includes the [OpenSSL license and public trust anchor notice](assets/licenses/PrinterTLS.txt). See [printer networking](../docs/printer-networking.md) for source references and scope. Build 17 obtains verified printer roots only at user request. The [Unicode License v3 notice](assets/licenses/Characters-Unicode.txt) accompanies the grapheme tables used by the characters package.

The independent client includes its MIT notice and a Material Icons notice under `assets/licenses/`. The latter credits Google, identifies Flutter's font subsetting and includes both the SDK's CC BY 4.0 text and the upstream Apache 2.0 text. Open **Settings → Info → Open-source licenses** for client and dependency notices. **Settings → Slicing server** shows the source address of the configured service.

The [client rights record](../docs/client-rights.md) documents the scope of the project owner’s confirmation for earlier original client contributions and original Core contributions reused in the client. The MIT grant also covers the client-side Dart and Swift changes emitted by the independent staging scripts. Original client tools share this grant. The separate Core repository contains the server and its own build tools. See the [technical review](../docs/independent-ipad-review-17.md) for shared protocol messages, upstream catalogs and remaining provenance checks.
