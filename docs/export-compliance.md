# Encryption documentation for TestFlight

## Independent iPad build 0.4.2 (17)

This iPad variant links OpenSSL 3.5.10 for local TLS on MQTT, plain `.gcode` upload, file listing, and selected time-lapse retrieval over FTPS, and printer camera streams. The three public printer roots are provisioned in the app after explicit HTTPS download or offline import. The app uses them only for printer TLS and does not change iPadOS trust settings. Bambu Cloud account and print features have been removed. Re-evaluate the exact signed archive and its territorial availability before submission. The answers below describe earlier builds. [Printer networking](printer-networking.md).

December 13, 2026 rename & recreation update: The app has been renamed to **Mobile Slicer** with a new original icon (`docs/branding/mobile-slicer-icon-v1.png`), unified identifier **`de.appcreation.mobileslicer`** on both iOS and Android, and a fresh App Store Connect record (**`6846671348`**, SKU `appcreation-mobile-slicer`) replacing the removed `6845617682` (`de.appcreation.orcaslicermobile`) record. Note that the accepted ANSSI declaration (**Dossier n° 36076166**, December 12, 2026) named the previous product *Orca Slicer Mobile* (`de.appcreation.orcaslicermobile`); before enabling France on `6846671348`, submit an updated ANSSI declaration reflecting **Mobile Slicer** (`de.appcreation.mobileslicer`) or exclude France initially while the updated declaration is processed.

December 12–13, 2026 update: **Official ANSSI French encryption declaration completed and accepted.** On December 12, 2026, AppCreation GmbH submitted the online declaration on `demarche.numerique.gouv.fr` (procedure `#127585`) for the then-named *Orca Slicer Mobile* (`de.appcreation.orcaslicermobile`, version `0.4.0 (build 10)`, App Store Connect app `6845617682`) with Sven Carstensen's signed official Section 3 attestation, updated product/technical/user brochures, company profile, and German commercial register extract dated December 4, 2026. ANSSI (**Bureau Contrôles Réglementaires**) accepted the filing immediately under **Dossier n° 36076166** and issued the official *Attestation de déclaration* (`attestation-dossier-36076166.pdf`, retained locally under ignored `Artifacts/anssi-2026-12-12/official-receipt/`). On December 13, 2026, `attestation-dossier-36076166.pdf` was uploaded to App Store Connect under **App Information → App Encryption Documentation** (`Standard encryption algorithms`, **France: Yes**), with verified Apple status **In Review**. Once Apple approves this document, build **0.4.0 (10)** can clear Export Compliance with France included.

December 10, 2026 update: company-account **Orca Slicer Mobile 0.4.0 (9)**, the icon update, has been signed and uploaded under `de.appcreation.orcaslicermobile`, App Store Connect app `6845617682`. Apple completed processing. Build 9 was observed as **Ready to Submit**, without a Missing Compliance blocker, and its external Beta App Review submission was accepted on December 10, 2026. The verified status is **Waiting for Review**. No encryption questionnaire was presented or changed during this submission. The cryptographic implementation is unchanged from build 8, whose accepted answers were **standard encryption outside Apple's operating system**, **France: No**. Build 8 was withdrawn from review and detached from both groups for the update. The closed beta excludes France, has no enabled public link, and will use individual invitations after eligibility confirmation. See [TestFlight preparation](testflight.md). The detailed inventory and submission history below refer to the earlier builds unless explicitly stated otherwise.

Historical status on December 5, 2026. **France is excluded from the first TestFlight beta at the maintainer's request.** Orca Slicer Mobile **0.4.0 (7)** was uploaded with Bambu Cloud printing removed. Its export-compliance answers were accepted and its verified external beta status is **Waiting for Review**. The former build 6 was withdrawn from review and removed from both tester groups. The earlier ANSSI preparation is retained locally but is not being pursued for this beta. No ANSSI declaration has been submitted and no authority-issued receipt or approval has been obtained.

## App Store Connect answers

Build 6 declared **standard cryptographic algorithms instead of or in addition to Apple's operating-system encryption**, with distribution in France set to **No**. Apple accepted these answers and allowed review submission before the build was withdrawn. Build 7 still contains standard TLS/OpenSSL. Its own answers were saved and accepted with the same standard-encryption category and **No** distribution in France, clearing Missing Compliance before review submission. No blanket encryption exemption is added to Info.plist.

The historical individual-account **Early testers (outside France)** group had zero testers and no public link; build assignments were removed on December 10. The new company group is **Closed beta (outside France)**. The saved build-specific testing instructions state that the beta is unavailable to testers in France. Future invitations must be limited to testers outside France; do not treat an export-compliance answer as proof of a geographic installation block. This concerns the beta scope, not a released App Store territory configuration.

## Historical App Store Connect requirement

The former Bambu Studio for iPad release 0.3.0 (5) also included standard cryptographic algorithms outside Apple's operating system. The France distribution answer was changed to **No** after the maintainer excluded France from the first test. Apple accepted these answers without requiring a French approval upload, and build 5 was submitted for external beta review on December 4, 2026. That app record was removed on December 5; its answers and review state do not transfer to the new Orca app.

When France was previously included, App Store Connect required a **French encryption declaration approval** file and disabled Save until it was attached. Apple describes the documentation requirement in its [encryption documentation reference](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/). The relevant French authority is [ANSSI](https://cyber.gouv.fr/reglementation/reglementation-identite-confiance-numerique/controles-reglementaires-cryptographie/controle-moyen-de-cryptologie/). Its [online declaration procedure](https://demarche.numerique.gouv.fr/commencer/declaration-relative-a-un-moyen-de-cryptologie) lists the company and product documents. A draft technical description is not an approval and must not be uploaded as one.

## Product and supplier facts for a filing

The current project name is **Mobile Slicer** (renamed and recreated December 13, 2026; previously *Orca Slicer Mobile* from December 5, 2026). Both iOS (`6846671348`) and Android use **`de.appcreation.mobileslicer`**; the removed company record (`6845617682`) used `de.appcreation.orcaslicermobile` and the earlier individual-account build 0.4.0 (7) used `de.appcreation.orcamobile`. The independent build uses LAN for Bambu printer communication. Any new ANSSI filing for `6846671348` must use the exact name **Mobile Slicer**, identifier **`de.appcreation.mobileslicer`**, and current version.

| Field | Current information |
| --- | --- |
| Supplier / maintainer | AppCreation GmbH, Germany |
| Contact | mail@appcreation.de |
| Website | https://www.appcreation.de |
| Product | Mobile Slicer, independent and unofficial; not an OrcaSlicer or Bambu Lab product or endorsement |
| Version | 0.4.2 (17), independent iPad client |
| App identifier (iOS & Android) | `de.appcreation.mobileslicer` |
| Platform | iPadOS 18.0 or later, arm64, iPad only |
| Intended price | Free |
| Primary function | Prepare 3D models, slice through a user-configured server, preview toolpaths, and communicate with printers on the local network |
| Source | https://github.com/SvenCarstensen/Mobile-Slicer |

## Build 7 source change

Bambu Cloud print upload/start, RSA slicer signing, certificate/CRL import and the signing-key storage APIs have been removed for 0.4.0 (7). The updated app deletes legacy cloud-print signing and pending-job Keychain entries while preserving account sessions. Standard TLS/OpenSSL remains necessary for LAN printer, camera and account connections, so this removal does not make the app operating-system-encryption-only. New uploaded builds must receive answers for their actual binary; France remains excluded.

## Cryptographic implementation evidence for uploaded build 6

- OpenSSL **3.5.10**, pinned source commit `938b2b47eb2a7c2d12fd0f23aa14b560249883ca`, is built and statically linked by `scripts/build_network.py` and `Core/Networking/CMakeLists.txt`. Both SSL and Crypto are linked; this is not operating-system-only encryption.
- Open Bamboo Networking and the MQTT implementation use TLS for printer/service connections. Printer file transfer and supported camera protocols also use encrypted connections. HTTPS account/API requests additionally use Apple's networking stack in `Core/Networking/HTTPApple.mm`.
- The former `Core/Networking/CloudCredentials.cpp` in build 6 parsed X.509 certificates and CRLs and performed RSA signing with imported keys of at least 2048 bits. It has been deleted from build 7; no production Bambu Lab private key was shipped.
- Build 6 stored account sessions and optional imported signing credentials in Apple's Keychain. Build 7 retains account sessions and removes the legacy signing entries. Local model editing and slicing do not require a cloud connection.
- No custom cryptographic primitive is implemented in the app adapters. The application-specific printer authentication format uses standard RSA primitives. Actual negotiated TLS versions/cipher suites depend on the linked library, protocol configuration, and peer; the minimum RSA import size is not a claim about a maximum supported key length.

### Inventory completed for the declaration dossier

An offline probe was linked against the existing arm64 iPad Simulator OpenSSL libraries. It generated a ClientHello into a memory BIO without making a network connection. The device and simulator algorithm build flags were compared. These checks describe the linked library's capabilities; they are not a physical-printer connection test or proof that every algorithm was exercised in the release IPA.

- The default context reports OpenSSL 3.5.10 and security level 2, and offers TLS 1.3 and TLS 1.2. The camera TLS wrapper sets a TLS 1.0 minimum, so protocol behavior must still be described per adapter and library policy. FTPS explicitly disables SSLv2 and SSLv3.
- The observed default cipher list contains AES-128/256-GCM, AES-128/256-CBC and ChaCha20-Poly1305. TLS 1.3 offers `TLS_AES_256_GCM_SHA384`, `TLS_CHACHA20_POLY1305_SHA256` and `TLS_AES_128_GCM_SHA256`. Legacy CBC suites include SHA-1 MACs; this is distinct from allowing SHA-1 certificate signatures.
- Offered key-agreement groups are `X25519MLKEM768`, `X25519`, `secp256r1`, `X448`, `secp384r1`, `secp521r1`, `ffdhe2048` and `ffdhe3072`. The inventory therefore includes the hybrid ML-KEM capability rather than assuming this is a classical-only TLS build.
- Offered signature capabilities include ML-DSA-44/65/87, ECDSA, Ed25519/Ed448, RSA-PSS, RSA PKCS#1 and DSA schemes. Negotiation, certificates and security policy determine actual use. Algorithm parameter-set numbers and public-key encoding lengths must not be described as symmetric key strengths.
- Compiled OBN TUTK camera code uses IOTC framing and a DTLS 1.2-compatible PSK handshake with custom wire conventions. It offers `ECDHE_PSK_WITH_AES_256_CBC_SHA384` and `ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256`, with X25519. The remote-camera UI workflow is not integrated; the dossier discloses this as compiled capability. Its SHA-256-derived PSK buffer length does not establish password entropy.
- MD5 is used for legacy RTSP Digest authentication and file/stream checksums. SHA-256 fingerprints, TLS HMAC/PRF/HKDF and internal post-quantum hash functions are listed separately in the dossier. MD5 checksum use is not claimed to authenticate files.
- Historical build 6 imported RSA signing identities of at least 2048 bits; that import was removed in build 7. The OpenSSL `OPENSSL_RSA_MAX_MODULUS_BITS` constant is 16384; it is not an end-to-end tested upper bound for every application operation. Symmetric record-encryption keys in the inventoried protocols are at most 256 bits.

If the French declaration is resumed later, the supplier must review and sign the completed declaration and attachments. Do not infer a legal exemption or a cryptographic certification from the app's non-security primary purpose.

## Documents and remaining steps

The repository already provides the product description ([README](../README.md)), technical architecture and limitations ([desktop parity](desktop-parity.md)), [user guide](user-guide.md), [privacy information](privacy.md), and [beta release notes](testflight.md).

The local filing folder now contains a company presentation, an official German commercial-register extract dated December 4, 2026, product and technical brochures, a combined user/administrator guide, and draft form responses. The complete review packet has 14 pages. Corporate attachments and the unsigned filing material are retained under the ignored `Artifacts/` directory and are not published in the repository.

The official procedure notice requires the declarant's signed attestation that the form and all attachments are accurate and prepared in good faith. Its official template is provided in section 3 of the authenticated form. If the French filing is resumed, portal sign-in, that signed document, updated attachments, and resolution of the live form's foreign-company/market-date fields remain before submission. The register extract will need refreshing if older than the permitted period. No signature, SIRET, market-release date or ANSSI dossier number has been invented.

The replacement beta has been submitted for Apple's review with France excluded. Adding France later requires reassessing the then-current requirements and supplying any applicable authority-issued document to App Store Connect before inviting French testers. The preparation dossier is not an approval and must not be uploaded in its place.
