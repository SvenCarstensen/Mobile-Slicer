# Bambu Lab LAN on iPad and Android

Mobile Slicer monitors and controls supported Bambu printers on the local network. It uploads plain `.gcode` files over authenticated FTPS. To begin a new job, select the uploaded file and start it on the printer. The app supports pausing, resuming, or cancelling an existing job when the printer allows it. [LAN client](../app/lib/services/bambu/) · [OpenSSL adapter](../app/native/printer_tls.c).

## Connect locally

1. Put the printer and tablet on the same trusted LAN. Allow local network access on the tablet and keep printer ports off the public internet. On the printer, check LAN mode and note its local IP address, serial number, and eight-character LAN access code. Review the model’s firmware and LAN settings if a service is unavailable. [Bambu Lab’s Developer Mode announcement](https://blog.bambulab.com/updates-and-third-party-integration-with-bambu-connect/).
2. Select the matching Bambu printer profile. In **Device**, enter the model, address, serial number and LAN access code. Leave **Remember printer** selected to save these details after the printer accepts the login. Clear it for a single session. The independent iPad client also offers this form before helper setup and requires a one-time certificate setup. To configure a saved print destination for the slicing profile, open its Wi-Fi settings, select **Bambu Lab LAN**, then tap **Test** and save. [Certificate setup](#one-time-certificate-setup-on-the-independent-ipad-client).
3. In **Device**, tap **Connect**. Compare the reported status and AMS trays with the printer. Tap **Refresh status** under **Printer details** to request a fresh report and firmware module versions. Tap **Load printer files** to check whether the printer’s FTPS file service is available.

Enter each printer’s address manually. The app does not discover or select printers automatically. If a connection fails, recheck the serial, access code, firmware settings, and network isolation. An authenticated MQTT connection confirms access to that service. Test file transfer and live view separately. Backgrounding closes the connection and cancels an active upload. Reconnect after returning.

## Upload a G-code file

- **From the workspace.** Slice with the matching machine profile and select **Send G-code** in the toolbar or **Upload .gcode** in **Device**. Review the destination, file, and settings before approving the transfer. Both platforms can slice on-device or use a configured server. The independent iPad edition uses the server. [Slicing server](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md).
- **From the independent iPad setup screen.** Open **Bambu Lab LAN**, connect, then tap **Choose .gcode file**. Select a local file in Files, confirm it was prepared for the target printer, and tap **Upload**. This standalone route works before slicing server setup.

The app sends the raw text file and saves it with a unique `.gcode` name. `.3mf` and `.gcode.3mf` packages are rejected, including a ZIP archive renamed to `.gcode`. A completed transfer confirms the file was accepted by FTPS. Use **Load printer files** to see the uploaded name, then select and start it on the printer if the firmware allows printing that file from storage. Mobile Slicer uses Bambu Lab LAN for Bambu uploads. The existing workflows for other HTTP print hosts are unchanged.

## One-time certificate setup on the independent iPad client

Independent iPad build **0.4.2 (17)** starts without bundled printer roots. Open **Bambu Lab LAN** in initial setup, the Device tab, or the printer’s Wi-Fi settings. Choose one of these setup options before connecting.

- **Download certificates** retrieves the public `printer.cer` file from the pinned Bambu Studio revision. The download uses HTTPS and sends no printer address, serial number, access code, model data, or camera frames to GitHub. [Download source](https://raw.githubusercontent.com/bambulab/BambuStudio/cf1945fdbcd4b12545b6c32d6d1bc220a032834e/resources/cert/printer.cer).
- **Import file** works offline. Save the exact `printer.cer` from the linked revision to a location available in Files, then select that file in the app. [Pinned `printer.cer`](https://github.com/bambulab/BambuStudio/blob/cf1945fdbcd4b12545b6c32d6d1bc220a032834e/resources/cert/printer.cer).

The app checks the SHA-256 fingerprints of the three expected public roots and keeps only those roots in its own application data. It does not change iPadOS trust settings. Once the app displays **Printer certificates verified.**, proceed with the LAN connection. Community iPad and Android builds include the public roots. [Certificate validation](../app/lib/services/bambu/printer_trust.dart).

## LAN capability matrix

The table describes implementation and automated coverage. Availability on a physical printer depends on the model, firmware, accessories, and LAN settings. Optional fields appear when present in the printer’s reports.

| Feature | App behavior and limits | Implementation and evidence |
| --- | --- | --- |
| MQTT connection and Developer Mode | Authenticates on TCP 8883 and subscribes to printer reports. The app uses the configured serial to verify the TLS certificate chain, with wildcard matching disabled, and only connects to a local address. Firmware that restricts direct MQTT access requires a LAN setting that exposes it. | Local TLS identity and MQTT fixture tests. [Bambu Lab’s Developer Mode announcement](https://blog.bambulab.com/updates-and-third-party-integration-with-bambu-connect/) · [Community TLS notes](https://github.com/Doridian/OpenBambuAPI/blob/main/tls.md) · [MQTT 3.1.1](https://docs.oasis-open.org/mqtt/mqtt/v3.1.1/os/mqtt-v3.1.1-os.html). |
| Live status and layers | Shows reported job state, percent complete, time remaining, nozzle and bed temperatures and targets. **Printer details** adds the reported job name and current/total layers when the numbers are available. | Synthetic full and incremental reports. [MQTT status fields](https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md#pushingpushall) · [Details panel](../app/lib/features/device/lan_printer_details.dart). |
| Reported printer details | Shows reported speed, Wi-Fi signal, nozzle diameter, SD-card detection, chamber light state, and a camera-disabled indicator where reported. **Active filament** shows the reported standard AMS unit and tray or **External spool**. Chamber temperature appears for X1, H2, and H3 profiles when the printer sends a plausible reading. | The UI displays selected telemetry fields. [Details panel](../app/lib/features/device/lan_printer_details.dart). |
| Manual refresh and firmware modules | **Refresh status** sends one `pushall` status request and one `get_version` request. The app displays reported module names and software versions. The button is disabled while disconnected or busy. | Request and reply handling checked with local MQTT and controller tests. [Status request](https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md#pushingpushall) · [Firmware modules](https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md#infoget_version). |
| HMS and print errors | **Printer alerts** shows reported HMS codes and hexadecimal print error codes. Use the printer or Bambu Lab’s documentation to interpret a code. | Formatting and report handling checked with synthetic alerts. [Bambu Lab error-code guide](https://forum.bambulab.com/t/list-of-error-codes-for-bambu-lab-3d-printers/94436) · [Community HMS protocol notes](https://github.com/voska/bambu/blob/main/docs/protocol.md#hms). |
| Existing job controls | Pause, resume, or cancel an existing print when its reported state allows the command. Supported temperature, fan, light, speed, and calibration controls depend on firmware. The app blocks controls when the printer reports that vendor-signed commands are required (`fun` bit `0x20000000`). Read-only status refresh can still be requested. Resume of certain non-print operations requires the printer’s own controls. An MQTT acknowledgment confirms delivery to the broker; check the printer for execution. | Synthetic telemetry and command validation. [LAN workflow tests](../app/test/lan_workflows_test.dart) · [MQTT request and report formats](https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md#requests-and-reports). |
| AMS and drying | Shows reported units and trays. Where supported, offers load/unload, RFID reread, reader settings, spool switching, and current-operation controls. Load/unload, RFID, and settings require an idle printer. The **Active filament** detail shows the reported spool in use. AMS 2 Pro and AMS HT drying require supported addresses, firmware capability, and compatible telemetry. Starting drying during a print and rack or multizone dryers are outside this workflow. | Offline command and range tests use synthetic reports. Physical heating and hardware addresses still need validation. [AMS dryer fields](https://synman.github.io/bambu-printer-manager/data-dictionary/#amsdryerstate) · [AMS drying request](https://synman.github.io/bambu-printer-manager/mqtt-protocol-reference/#ams-filament-drying). |
| Camera | Renders a printer-provided TLS JPEG stream on TCP 6000 or RTSPS/H.264 on TCP 322. Auto selects a transport by model, and the settings allow switching modes. Full screen and reception diagnostics are available. Recording and timelapse commands target the printer’s own storage if exposed by firmware. | Local tests for both transports and lifecycle. [Community video protocol notes](https://github.com/Doridian/OpenBambuAPI/blob/main/video.md) · [RTSP](https://www.rfc-editor.org/rfc/rfc2326) · [RTP for H.264](https://www.rfc-editor.org/rfc/rfc6184). |
| File list and upload | **Load printer files** shows root entries and sizes through MLSD or LIST. Upload accepts only plain `.gcode` over implicit FTPS, TCP 990 plus passive ports on the verified printer. TLS session reuse is available on data connections. Start new Bambu jobs on the printer. The general file list is read-only and has no download or delete action. | Local tests cover file bytes, TLS session resumption, certificate identity, archive rejection, and no print-start request. [FTPS tests](../app/test/bambu_ftps_test.dart) · [RFC 4217](https://www.rfc-editor.org/rfc/rfc4217). |
| Time-lapse clips | Tap **Load timelapses** to list supported MP4 and AVI files in `/timelapse`. Tap **Save or share video** beside a clip of up to 512 MiB to retrieve it over FTPS and open the tablet’s share sheet. The original stays on the printer. Availability depends on firmware, storage, and whether the printer recorded a clip. | Physical media workflows still need validation. [Community FTPS and time-lapse observations](https://github.com/voska/bambu/blob/main/docs/protocol.md#ftps-upload-and-read-only-downloads). |

Bambu Lab’s announcement describes optional Developer Mode for X1, P1, A1, and A1 mini, configured on the printer, and says these direct protocols are outside its supported integration. Check your exact model and firmware for which services it exposes. A model or nozzle appearing in the slicer catalog only establishes profile availability. Configurations that expose only Bambu Connect’s authorized workflow, printers without the required LAN endpoints, and streams that require a cloud relay are outside this app’s direct LAN support. Firmware can also accept a file transfer without offering that file for manual printing. [Bambu Lab’s announcement](https://blog.bambulab.com/updates-and-third-party-integration-with-bambu-connect/) · [Community video protocol notes](https://github.com/Doridian/OpenBambuAPI/blob/main/video.md).

LAN credentials and camera frames stay outside the slicing service. Bambu account access and history have been removed from both platforms. Launching the updated app clears retired local Bambu session data without a remote sign-out. [Privacy information](privacy.md) · [OpenSSL 3.5.10 and certificate notices](../app/assets/licenses/PrinterTLS.txt).

## Validation scope

Use the checks below for the current app. The earlier build 16 prototype and its separate package findings are recorded in the [historical build 16 review](independent-ipad-review-16.md). Focused host tests with native TLS cover raw upload, status and alerts, AMS controls, camera streams, and certificate checks. These tests use local peers and synthetic data. The mobile integration fixtures also use local peers. Physical printer, tablet, and time-lapse storage checks remain separate.

## Reproduce the checks

Use disposable simulators and emulators. Build native dependencies as described in the [README](../README.md#build-it-yourself). Run the FTPS peer from the checkout in a separate terminal for the duration of the mobile network tests. It binds only to loopback, uses synthetic credentials and handles one test at a time.

```sh
python3 app/integration_test/ftps_peer.py
```

For the Android emulator, reverse the two fixture ports. Run the tests sequentially. The staging command replaces the independent build directory.

```sh
adb -s "$ANDROID_ID" reverse tcp:39090 tcp:39090
adb -s "$ANDROID_ID" reverse tcp:39091 tcp:39091
python3 scripts/build_store_client.py --test-stage
(
  cd Build/independent-client/app
  flutter pub get
  for suite in network camera store_print_host; do
    flutter test "integration_test/${suite}_test.dart" -d "$IPAD_ID" || exit
  done
)
(
  cd app
  for suite in network camera; do
    flutter test "integration_test/${suite}_test.dart" -d "$ANDROID_ID" || exit
  done
)
adb -s "$ANDROID_ID" reverse --remove tcp:39090
adb -s "$ANDROID_ID" reverse --remove tcp:39091
```

Stop the peer after use. On a macOS development host with Homebrew OpenSSL, run the full Flutter suite with native TLS tests enabled.

```sh
cd app
p=$(brew --prefix openssl@3)
mkdir -p build
clang -dynamiclib -Wall -Wextra -Werror -I"$p/include" native/printer_tls.c -L"$p/lib" -lssl -lcrypto -o build/libprinter_tls.dylib
MOBILE_SLICER_FTP_TLS_TEST_LIBRARY="$PWD/build/libprinter_tls.dylib" flutter test
```

Loopback tests exercise synthetic status and AMS data, firmware and HMS reports, TLS identity failures, rejected access codes, FTPS session resumption, raw `.gcode` transfer, archive rejection, and both video transports. The integration fixture checks that the upload does not issue a start command. On a fresh independent iPad install, also verify setup and local file selection before connecting to a physical printer. Check whether each target firmware lists and accepts the uploaded file and verify printing and heating behavior on the printer itself.
