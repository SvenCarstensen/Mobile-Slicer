# User guide and workflows

This is an early development snapshot. See the [README](../README.md) and [desktop parity report](desktop-parity.md) for current capabilities and limitations. Project documentation is in English.

## Slicing server

On iPad and Android, choose a printer, import a model and tap **Slice plate** to generate G-code on the tablet. The app includes the presets for offline use. To use a computer for slicing, open **Settings → Slicing server**. TestFlight build 18 and the independent remote-only edition require a server.

### Connect a computer on your home network

1. Install [Mobile Slicer Helper](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/desktop-helpers.md) for your computer and open it. Connect the iPad and computer to the same trusted network. Accept local network access when prompted.
2. In the iPad slicing server settings tap **Find a computer** and select its name. If the computer is missing, choose **Connect iPad** in the helper and **Scan pairing QR code** on the tablet. Allow camera access for scanning.
3. Compare the six digits on the iPad and the computer. Only confirm a request if both codes match. Once connected, select a printer and import a model. Keep the computer awake.
4. To remove an iPad, choose it under **Connected devices** in the helper and click **Remove device**. Forget the connection on the iPad under **Settings → Slicing server**. A replacement computer needs a new pairing.

### Use a Docker server

See [the server installation guide](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md). Use the slicing server settings below. The remote-only iPad edition also offers **Manual server setup** at startup.

Open **Settings → Slicing server**. Enable **Use a self-hosted slicing server**. Enter the HTTPS origin and access token from the server installer. Tap **Test connection**, then **Save**. A different origin requires re-entering the token. If connection fails, check the network, certificate, server version and token. Remote jobs do not fall back to local slicing. In a local-capable build, switch the option off and tap **Save** to slice on the tablet again. This also works when the computer is offline.

A remote server receives job files and print settings and generates the instructions sent to the printer. Use a server you trust. See [privacy](privacy.md). Printer passwords and the server token have separate settings.

## Language, credits and print settings

Starting with 0.4.2, Mobile Slicer uses the primary device language on first launch. English, German, French and Spanish include regional variants. Other languages fall back to English. Use the gear in the title bar or **File → Settings → Language**. Select **Device language** to follow future system changes. A manual selection takes effect immediately, stays on this device and leaves the current project open. Names from imported files, vendor presets, printer responses and external websites can use their original language.

**Settings → Info** shows the app build, the OrcaSlicer engine version, community credits and open-source licenses.

In **Prepare**, the **Process** section has five tabs for **Quality**, **Strength**, **Speed**, **Supports** and **Other**. The **Advanced settings** switch above the process preset starts off. Enable it to see more settings in each section. Hidden changes still affect slicing. Each search covers its own section and accepts both English and translated setting names.

- Tap the pencil next to the printer to edit **Printer settings**. The Wi-Fi button opens the connection controls.
- Tap the pencil next to a filament and select **Filament settings** to adjust its temperature, flow or cooling. Check the slot number shown at the top. Editing or resetting a slot leaves the other slots unchanged. Settings that apply to every slot are marked **Shared by all filaments**.

## Printer and material profiles

Choose the printer button in Prepare to search by manufacturer, model or nozzle. The catalog contains all 1,201 registered OrcaSlicer 2.5.4 printer/nozzle presets plus eight Bambu H3C/P3C additions. Processes and materials load for the selected manufacturer. Round beds and printers with a centered origin are shown using their actual outline; the exported G-code uses the printer's physical coordinates.

Select the intended nozzle, process, material, and plate type before slicing. A profile identifies settings for the selected machine. Physical compatibility needs separate testing. The app sends plain `.gcode` to Bambu printers over LAN and uses the configured host workflow for other printers.

Orca rejects objects with an empty first layer. If a tilted object only touches the bed at a point or edge, enable supports, orient it on a suitable face, or cut the bottom before slicing again. The app preserves the native check and shows its per-object explanation.

### Import a desktop printer preset

1. Export a printer preset from OrcaSlicer and copy the `.json` or `.orca_printer` file to your tablet. In **Prepare**, open the printer picker or **Printer settings** and choose **Import OrcaSlicer printer preset …**.
2. Select a printer if the bundle lists several. Check the base printer and nozzle. The app resolves inherited settings against the installed catalog and any parent presets included in the bundle. A missing or ambiguous base, a different bed or an incompatible nozzle prevents the import.
3. Check the supported overrides and skipped keys. Expand each G-code field to review the actual commands. Use files from trusted sources. For custom firmware, check that the start and end sequences match your firmware and that any macros they call are installed.
4. Choose **Import and select**. This changes the active printer, resets the current profile selections and invalidates earlier slices. The catalog original stays available. A repeated import of the same settings reuses the saved copy. Different settings under the same name get a numbered copy.
5. Select the process and filament, slice a test model and inspect the generated G-code before sending it to the printer. Set up Wi-Fi separately. To delete a copy, select it, remove any saved connection, then choose **Remove imported printer** in **Printer settings**.

The app reads the file locally. It imports supported machine templates, G-code flavor, motion limits and retraction options. It skips host settings, credentials, post-processing programs, bed artwork, filament presets and process presets. No Orca Cloud account or subscription is used. The selected local engine or slicing server validates and uses the approved settings. Importing a preset never starts a print.

The importer accepts up to 512 KiB per JSON file and 16 MiB per bundle, with up to 32 printer presets in one bundle. The printer setup file holds up to 64 local copies within its size limit.

## Workspace and transformations

The app keeps the full mesh on import. Starting at 500,000 triangles across the project, a notice warns that editing and slicing may take longer. The notice disappears automatically. Files are limited to 100 MiB each and projects to 2,097,150 triangles. Compressed projects also have separate expansion limits. For remote slicing, update the Docker image along with the app to use the higher triangle limit.

Touch and hold an object for approximately 0.35 seconds with a finger or Apple Pencil, then drag it on the plate. Height and orientation are preserved; releasing creates one undo step. In **Prepare** on iPad and Android, drag an empty area with one finger to rotate the view. Drag with two fingers to pan between print plates without switching the active plate. Spread or pinch two fingers to zoom around their midpoint. **New project** opens an empty plate without an import overlay. **Import** and **Example cube** remain available in the toolbar.

With a mouse on Android, including Samsung DeX, hold the middle button (press the wheel) and drag to pan the view. Scroll up to zoom in or down to zoom out. The point under the pointer stays in place. These controls work in **Prepare** and **Preview**.

Select one object, or use **Select all** in the plate menu, then activate **Move**, **Rotate**, or **Scale**. Red/green/blue represent X/Y/Z. Arrows move along printer axes; rings rotate about those axes through the model center. Square handles scale along local model axes; the white XYZ handle scales uniformly. Touch targets are at least 44 points wide. Camera-parallel axes use offset handles with dashed connections. Drag a handle directly, without holding first; an overlay displays millimeters, degrees, or percentages. Tap the active tool again to hide its handles.

For multiple objects, handles appear at the center of the combined world bounds. Move, rotate, axis scaling, and uniform scaling affect the whole selection, including spacing. Group scaling uses printer axes. **Enter transform values** displays absolute values for individual objects and relative changes for groups.

Rotation and scaling preserve the model/selection center; height remains editable. **Drop to bed** restores bed contact. Native GPU previews do not modify geometry buffers. Releasing commits one undo step and invalidates outdated slices. Cancellation, zoom during a gesture, selection/tool changes, new scene data, or backgrounding discard the active preview. Shared Dart logic applies the whole selection atomically, preserving mirroring and object settings for 3MF and slicing. Nonuniform group scaling of rotated objects can produce shear, which is baked exactly into new local geometry; undo restores the original buffers. Uniform and axis-aligned scaling remain normal scale values. Unselected objects and other plates remain unchanged. Selection and scene revision are both checked at release.

## Plate menu and labels

Touch and hold an empty plate area to open its menu: select/delete all, arrange, expand/collapse the object list, remove/reorder plates, add primitives/text, edit the name, and lock. The corresponding desktop-style icons are beside the plate. Locking prevents automatic arrangement/orientation but allows manual editing. Plate name, order, and lock state support undo/redo and iPad 3MF persistence. Plate settings currently contain the name and lock.

**Auto orient** uses the original Bambu algorithm to minimize support area, considering the preset overhang angle and auxiliary fan. It processes printable objects on the active unlocked plate in the background, retains their XY centers, and places them on the bed. Geometry, scale, mirroring, and settings remain editable. Results commit together in one undo step. Cancellation waits for the current object, then discards all intermediate results; invalid models also leave the plate unchanged. Use **Arrange** afterward to resolve any overlaps.

**Show layer labels** displays object names on models, as in the desktop command. Labels follow the camera and objects, indicate selection, and do not intercept touch/Pencil input. Toggling them does not change the project or slicing result.

## Selection, presets, and multiple plates

**Multi-select** toggles objects into/out of the selection by tapping either the viewport or object list. **Selection tools** provides an in-app clipboard, center, fit, align/distribute, and move to another plate. Cmd+A/C/X/V and Escape are supported. **Duplicate** and **Drop to bed** apply to the whole selection. This clipboard is not system-wide 3MF exchange.

Under **Model tools**, **Adaptive layer heights** uses the original Bambu algorithm with quality/speed and smoothing controls. The saved curve is displayed and preserved in 3MF. Printer changes, rotation, scaling, and geometry changes remove affected curves; recalculate them for the new geometry. **Simplify model** uses the original quadric method and supports undo.

To save a process preset, tap the save icon beside the process name. To save one filament’s effective settings, tap its pencil, then **Save custom preset**. Preset selection marks user presets and allows deletion. **Project** imports/exports the local library. Imports create independent copies. The library stays on the tablet and exports in the app’s JSON format.

**Slice all plates**, beside **Slice plate** and in Project, skips empty plates and creates separate G-code/3MF packages and previews. Preview includes a plate selector. Cancellation preserves completed plates; later scene/settings edits invalidate result mappings. **Export completed plates** opens the share sheet with individual packages and does not start a print.

## Painting, volumes, and cutting

In **Prepare → Paint model**, choose filament, support, seam, or fuzzy skin. Pick a value or the eraser, then select a tool. Use one finger or a stylus to paint, drag with two fingers to rotate the view, and pinch or spread two fingers to zoom.

- **Brush** paints along a stroke with an adjustable radius.
- **Smart Fill** starts at the tapped triangle and grows across shared edges. A smaller angle stops the fill at shallower bends. Increase the angle to follow a rounded surface.
- **Paint Bucket** replaces a connected area with the same paint value. Tap an unpainted area to fill it up to an existing boundary.
- **Height Range** uses the two handles to select heights in millimeters above the bed. Tap the model to paint triangles whose centers fall inside that band, including the back of the part.

Each fill can be undone in one step. The tools work on existing triangles, so a large triangle can extend beyond a height boundary. Painting does not subdivide or simplify the model. Marks are saved with the 3MF project and used for slicing.

Large fills use a compact format to keep projects small. Update Mobile Slicer on devices that will reopen the project and update the [slicing server](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md#connect-a-tablet) if you slice remotely.

Additional parts, negative volumes, parameter modifiers, and support enforcers/blockers remain individually editable with handles and follow their parent. Infill density and wall loops can be set locally; other valid settings are available under Object. STL export of projects with additional volumes is rejected with a recommendation to save 3MF, so cutouts/local settings are not silently lost. Lossless re-import applies to the app's own projects, not arbitrary desktop 3MF files.

**Cut** and **Advanced cut / connectors** open an interactive mode for one printable parent without additional volumes. XYZ arrows move the plane; X/Y rings tilt it. Yellow shows the plane/intersection, blue the upper half, orange the lower half. **Cut options** provides numeric position/tilt, which halves to keep, and **Lay on cut faces**. **Reset cut plane** restores a horizontal plane through the center while preserving connector options.

Choose **Dowels** or **Dovetail**, then **Position connectors**. Drag numbered markers on the plane, or use local U/V handles. Up to 16 dowels are supported; at least one remains while that type is active. Select a marker or **Dowel 1 …** in the toolbar, then add/remove/move it. Numeric options edit only the selected position; diameter, insertion depth, and clearance apply to all dowels. The orange handle rotates the single through dovetail. Width is its narrow side, height its full joint height; the halves slide together sideways. Position, flank angle, direction, width clearance, and depth clearance are adjustable.

Handles have 44-point targets. On nearly edge-on planes, free dragging follows the visible axis; offset U/V handles expose the other axis. U/V are plane axes, not bed X/Y. The preview and native cut use the same explicit basis, including tilted/downward-facing planes. The model changes only when **Cut** is pressed, in one undo step. Cancel/Escape discards the draft. Selection, plate/tab, or geometry changes leave cut mode. Camera, zoom, resize, or background changes cancel an active gesture but preserve its last committed draft. Scene/draft revisions reject late callbacks.

Cuts outside model bounds, overlapping dowels, and sockets outside the bounds disable cutting. Native geometry validation also requires sufficient material over the insertion depth in both halves, so cavities or unsuitable cross-sections may be rejected at execution. Cuts reset painting and layer-height curves; undo restores them. Arrange the parts afterward. Printed connector fits still need physical testing.

## Preview

Preview opens in 3D after slicing or G-code import. Drag with a finger/Pencil to rotate the bed and toolpaths, pinch to zoom. **Top view** switches to flat panning; **3D** returns to rotation. **Reset view** restores the starting perspective and zoom without changing layer selection.

In **Preview → 3D**, an hourglass appears while Mobile Slicer prepares the toolpaths for the GPU. The iPad uses Metal. Android tries Vulkan 1.0 first and uses OpenGL ES 3.0 if Vulkan is unavailable or initialization or upload fails. The Android **Prepare** viewport continues to use OpenGL ES 3.0.

When you rotate or zoom, build 27 draws the toolpaths at 75% of the usual width and height. If two consecutive frames take longer than about 16.7 ms each, the app reduces both dimensions to 50% for the rest of the movement. Full resolution returns after 160 ms without camera changes. The same geometry stays on the GPU across resolution and layer-range changes. The controls and bed retain their usual resolution. Slicing and G-code are unaffected.

The GPU geometry limit in build 27 is 256 MiB, including travel moves. Android also checks available memory before uploading the mesh. The preview falls back to CPU rendering when the mesh is too large, available memory is insufficient for the upload, or GPU rendering fails. Top view uses the CPU. Above 30,000 segments, GPU previews use a simpler extrusion profile with less bevel detail in close-ups.

Since build 26, generated preview JSON files can be up to 512 MiB on iPad and Android. This limit is separate from model and G-code file sizes. The three-million-segment limit still applies. The remote Helper also limits all result files combined to 256 MiB.

Zoom in on a layer in **3D** to see the lit tops and sides of individual extrusion paths. Rotate the view to inspect where adjacent paths meet.

![Shaded infill and perimeter paths on the first layer of a 32 mm square, captured on an iPad Pro simulator](images/10-shaded-toolpaths-ipad.png)

The vertical slider has two handles. The lower handle selects the first visible layer, the upper handle the last; both are included. The full range shows the complete model. Moving the handles together shows one layer; they can be separated again. A one-layer result remains visible with the slider disabled. Layers outside the range are hidden, and selected layers retain full color. The layer and Z ranges are shown. Camera changes do not alter the range, and preview changes do not alter the model or print file.

### Pauses and manual filament changes

1. Slice the plate, open **Preview**, and set the upper handle to the layer that should start after the pause. The first layer cannot have an event.
2. Open **Layer events**. Choose **Pause print** or **Change filament** if the printer profile supports it. For a manual change, pick a preview color. The new color appears from that layer onward in **Filament** view. At the printer, change the spool and resume the job manually.
3. Use **Layer events** to review or remove entries. Choosing another event at the same height replaces the old one. Slice again before exporting or sending. The app checks each event against the generated G-code.

Events belong to the plate and are saved at the exact print height in the Mobile Slicer 3MF project. If you change layer heights and an event no longer matches, remove it and select a new layer. Use layer-by-layer printing with spiral mode off. Manual changes require a single filament in the slice. Imported G-code is read-only. Remote slicing requires a [server with layer event support](https://github.com/SvenCarstensen/Mobile-Slicer-Core/blob/main/server/README.md#connect-a-tablet).

## Direct printer communication

All current tablet builds include [direct Bambu Lab LAN access](printer-networking.md), HTTP print hosts and file export.

For a **Snapmaker U1**, select its printer profile and save its local Moonraker address in **Wi-Fi**. Choose **Automatically sync U1 filament** to read the loaded materials and colors when you save the connection or select the profile. For a one-time refresh, tap **Sync filament from Snapmaker U1** in the filament header. The app follows the project’s physical toolhead assignments. Empty heads and materials without a matching preset keep their project settings. Review those slots before slicing. Synchronization only reads printer data.

Start with HTTPS. If a local host supports only unencrypted HTTP, enter its full local URL and explicitly approve that address. This approval covers one scheme, host and port. Recheck older configurations after updating. Use a numeric local IP address for the embedded HTTP web view. Credentials sent over plain HTTP can be read on the network.

Check the destination, file, printer, material and settings before approving a job. Imported G-code and profiles need a separate compatibility check. If the file or destination changes, review the job again. The app cannot verify the contents of files already stored on a remote printer from their names alone.

On the independent iPad setup screen choose **Bambu Lab LAN** to use a printer before configuring a server. The temporary session provides live status, camera, controls, file listing, and upload of a file already available in Files.

In **Device**, enter the model, local IP, serial number and eight-character LAN access code. Leave **Remember printer** selected and tap **Connect**. After a successful login, reopening the app restores the form for that printer profile. Tap **Connect** to reconnect. For a single session, clear **Remember printer** before connecting. **Forget remembered printer** removes the saved form. The standalone **Bambu Lab LAN** screen on the independent iPad client remembers its own printer.

In the printer profile’s Wi-Fi settings, **Test** verifies printer identity and MQTT login before saving a print destination. Check LAN mode and [Developer Mode availability](https://blog.bambulab.com/updates-and-third-party-integration-with-bambu-connect/) for your firmware. The tablet verifies the printer’s certificate chain and serial number. The independent iPad build requires one-time in-app certificate setup before the first Bambu LAN connection. Community iPad and Android builds include the public roots. [Set up printer certificates](printer-networking.md#one-time-certificate-setup-on-the-independent-ipad-client).

For Bambu in the workspace, slice with the matching profile or open compatible G-code. Choose **Send G-code** in the toolbar or **Upload .gcode** in **Device**. Review the file, destination, and settings. In the standalone iPad LAN screen, tap **Choose .gcode file** and pick the file from Files. Confirm that imported G-code was prepared for the selected printer and approve **Upload**. Bambu upload accepts plain `.gcode` files, including files generated on another device. `.3mf` and `.gcode.3mf` packages are rejected. Once the transfer completes, use **Load printer files** to locate the uploaded file and start it on the printer.

For supported HTTP hosts, the existing **Print** confirmation and start options remain available. Backgrounding disconnects Bambu LAN and cancels an active upload. A print already running stays under the printer’s control. Reconnect after returning.

Enter printer addresses manually. The app does not discover printers automatically. **Printer details** shows reported job and layer progress, speed, Wi-Fi signal, nozzle diameter, SD-card detection, chamber light, firmware module versions, and HMS or print error codes when available. Tap **Refresh status** to request a fresh status report and firmware versions. The app can pause, resume, or cancel an existing print when the reported state permits it. The app blocks controls if the printer reports that vendor-signed commands are required. [LAN features and firmware limits](printer-networking.md#lan-capability-matrix).

AMS includes load/unload with a temperature dialog and optional extruder, RFID rereading, reader settings, automatic spool switching, and current-operation controls. Load/unload, RFID, and reader settings are blocked during printing. **Active filament** shows the reported AMS tray or external spool. Offline command checks cover AMS addresses 0–15 and slots 0–3. “Sent” does not confirm execution.

Detected AMS 2 Pro (45–65 °C) and AMS HT (45–85 °C) support drying start/stop, material, duration (1–72 hours), and telemetry. Firmware capability and blocking reasons are checked before sending. Settings must suit every loaded filament and spool. Drying continues on the printer after the app closes. Rack dryers, spool rotation, and starting drying during printing remain unsupported. Physical hardware/firmware validation is pending.

## LAN camera

**Start live view** in the connected device panel starts the LAN camera. Automatic mode chooses MJPEG for P1/A1 and RTSPS for X1/X2/P2/P3/H2/H3; it can be overridden. TLS verifies printer CA and serial number. H.264 is rendered natively; permission for the iPad's own camera is unnecessary. Disconnecting or backgrounding closes the stream.

Full screen and reception diagnostics are available. Recording and time-lapse commands use storage on the printer. Tap **Load timelapses** to list available MP4 and AVI clips. Tap **Save or share video** beside a clip to retrieve it and open the tablet’s share sheet. The original stays on the printer. Availability depends on the model, storage media, and current job. Physical camera and firmware checks remain open.

## Updating from a build with Bambu account access

Bambu account sign-in, linked-printer status, and cloud history have been removed from both platforms. The app clears its old Bambu session data on launch. This local cleanup does not sign out or revoke a session at Bambu Lab. Open **Device** and enter the printer’s LAN details to check its current status.
