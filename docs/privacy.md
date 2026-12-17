# Privacy information

Updated December 17, 2026 for Mobile Slicer 0.4.2 on iPadOS and Android.

Mobile Slicer is an independent, unofficial project maintained by AppCreation GmbH. It is not an official OrcaSlicer or Bambu Lab product and is not endorsed by either. Privacy questions and deletion requests for feedback sent to the maintainer can be addressed to **mail@appcreation.de**.

## Local work

Model preparation, editing, slicing, and toolpath preview run on the tablet. Projects, imported model copies, presets, and generated print files are stored in the app's local storage or a location you select. File import, export, and sharing use the system document picker and share sheet. A cloud storage provider you choose in those system interfaces processes files under its own policy.

Your language choice and the state of the **Advanced settings** switch stay on your device. Temporary files use the application cache. The app removes disposable sharing copies after the share operation and cleans up old sessions on subsequent launches. Saved projects and exports remain at the location you selected.

The app does not include advertising, cross-app tracking, or an AppCreation analytics service. Local slicing does not upload models to AppCreation or require an account.

## Optional printer and account connections

Starting with 0.4.2, saved printer connections are encrypted with a key protected by the iPadOS Keychain or Android Keystore. Migration checks the stored copy before removing legacy connection files. If storage is unavailable, the old files may remain until migration succeeds. Previously exported copies and backups are unaffected. You can clear a saved connection from the printer connection dialog.

When you connect a printer, the app uses its IP address, serial number, and LAN access code to communicate with that printer. Printer status, AMS information, file listings, and camera images are requested when you use the corresponding features. Uploading or starting a LAN print sends the selected print file and commands to your printer. These operations do not use an AppCreation server.

Optional Bambu account sign-in opens Bambu Lab's website. Credentials entered there are handled by Bambu Lab. The app receives the account session needed to request your linked printers, status, and history from Bambu services. Account session data is protected by the iPadOS Keychain or Android Keystore. Sign out in the app to remove the saved account session. The retired cloud-print feature's imported signing credentials and pending-job record are removed from the app's Keychain entries when the updated app opens; original user-selected files remain in their storage location. Bambu Lab's services and any linked third-party sign-in provider apply their own privacy policies. Review the policy linked on their sign-in page before signing in.

Bambu Cloud print upload and print start have been removed. The app does not upload project/model files to Bambu Cloud. LAN print transfer sends the selected print package directly to the connected printer. No slicer signing-key import is available.

## TestFlight and voluntary feedback

Apple operates TestFlight and may provide installation, usage, crash, and feedback information through App Store Connect under Apple's TestFlight terms and privacy policy. This is separate from the app's own code. If you send a screenshot, log, email, or GitHub issue, the maintainer receives the information you include. GitHub issues are public. Remove account tokens, access codes, printer serial numbers, private model files, and unrelated personal information before posting publicly.

## Storage and controls

You can work without a cloud account and deny local-network access when not testing a printer. Manage local-network permission through system settings where available. Delete exported files in their selected storage location; removing the app removes its app-container data, but exported copies and Keychain entries can have different lifetimes. Sign out before uninstalling when you want to clear the saved account session. The updated app automatically removes legacy cloud-print signing entries when opened. Account data held by Bambu Lab must be managed through Bambu Lab.
