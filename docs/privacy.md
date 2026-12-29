# Privacy information

Mobile Slicer 0.4.2 on iPadOS and Android.

Mobile Slicer is an independent, unofficial project maintained by AppCreation GmbH. It is not an official OrcaSlicer or Bambu Lab product and is not endorsed by either. Privacy questions and deletion requests for feedback sent to the maintainer can be addressed to **mail@appcreation.de**.

## Tablet and self-hosted processing

Fresh installs of the local-capable iPad and Android apps slice on the tablet using bundled profiles. Models and settings stay on the tablet when slicing locally. Enabling remote slicing sends jobs to the server you select. An existing enabled server stays selected after an update. Layer preview, storage and display run on the tablet. The independent iPad edition, including TestFlight build 18, also uses its server for model and project imports, engine-assisted editing, profile processing, project exports, preset data and translations.

When you search for a helper, the iPad looks for local Bonjour announcements. These include a computer name, local address, port, protocol version and certificate fingerprint. The optional QR code contains connection details. Neither includes an access token. The computer displays pending requests, stores its own TLS identity and keeps authorized device addresses, pairing times and token digests in the current user's local profile. Remove a device in the helper to revoke its access. Pairing requires a matching confirmation code. The iPad pins the approved certificate and stores its token in Keychain.

The server receives uploaded files or geometry, project metadata that may include model names and embedded content, selected profiles, settings and the connection IP address. It returns results such as model data, toolpaths, G-code and print packages. Printer LAN credentials are separate from the server settings. Review project contents before uploading. Only connect to a trusted server. The operator and any proxy may see or retain data. The reference container processes files in temporary storage, accepts deletion requests after use and expires abandoned results after 15 minutes. A different operator may use different policies.

The server address and access token use the iPadOS Keychain or Android Keystore-backed storage. Use **Settings → Slicing server → Forget server** to remove them. HTTPS is recommended. Approving plain HTTP for a private IP exposes the token and job to anyone able to observe that traffic. Rotate the token at the server if exposed.

Your language choice and the state of the **Advanced settings** switch stay on your device. Temporary files use the application cache. The app removes disposable sharing copies after the share operation and cleans up old sessions on subsequent launches. Saved projects and exports remain at the location you selected.

The app does not include advertising, cross-app tracking or an AppCreation analytics service. The self-hosted feature does not use a central Mobile Slicer account or a default upload service.

## Optional local printer connections

Bambu printer connections run over LAN on iPad and Android. When **Remember printer** is selected, a successful login saves the model, address, serial number and LAN access code in protected storage on the tablet. Clear the checkbox before connecting for a single session. **Forget remembered printer** removes the details saved by the Device form. The printer Wi-Fi dialog manages separately saved print destinations. Printer credentials and camera images stay off the slicing server.

Starting with 0.4.2, saved printer connections are encrypted with a key protected by the iPadOS Keychain or Android Keystore. Migration checks the stored copy before removing legacy connection files. If storage is unavailable, the old files may remain until migration succeeds. Previously exported copies and backups are unaffected. You can clear a saved connection from the printer connection dialog.

When you connect a Bambu printer, the app uses its IP address, serial number, and LAN access code to communicate with that printer. The app receives status, firmware and alert reports, AMS information, file listings, and camera images when you use those features. If you choose a time-lapse clip to share, the app retrieves that clip from the printer and opens the tablet’s share sheet. You choose where to send or save it. Upload sends only the selected plain `.gcode` file to the printer over FTPS. Pause, resume, and cancel send separate commands for an existing job. Start a newly uploaded print on the printer. These LAN operations do not use an AppCreation server. Other compatible HTTP hosts receive the selected file and any print command you approve.

The app no longer signs in to Bambu accounts or requests linked-printer data, print history, or Bambu Cloud jobs. On launch after an upgrade it clears old app-owned Bambu account data from the device. This cleanup does not contact Bambu Lab to sign out or revoke the account session. Previously saved files in a user-selected location remain there.

The independent iPad build lets you download the public printer certificates once from a fixed GitHub URL. The download begins when you choose it and does not send the printer address, serial, access code, camera data, or model files. GitHub receives the normal connection metadata for the download, such as your public IP address. You can instead select the exact public `printer.cer` file in Files for offline setup. The app stores the verified roots in its own application data and uses them only for printer connections. It makes no changes to iPadOS trust settings. Community builds include the public roots. [Printer certificate setup](printer-networking.md#one-time-certificate-setup-on-the-independent-ipad-client).

## TestFlight and voluntary feedback

Apple operates TestFlight and may provide installation, usage, crash, and feedback information through App Store Connect under Apple's TestFlight terms and privacy policy. This is separate from the app's own code. If you send a screenshot, log, email, or GitHub issue, the maintainer receives the information you include. GitHub issues are public. Remove server access tokens, printer access codes and serial numbers, private model files, and unrelated personal information before posting publicly.

## Storage and controls

No cloud account is required. Denying local network access prevents connections to local servers and printers. Manage local-network permission through system settings where available. Delete exported files in their selected storage location; removing the app removes its app-container data, but exported copies and Keychain entries can have different lifetimes. Manage any data held by Bambu Lab directly with Bambu Lab.
