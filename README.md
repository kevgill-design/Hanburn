# HanBurn

**Version 0.3.9 · Intel and Apple Silicon macOS · Hanboost T1 / T1 Pro**

HanBurn is a native macOS application for designing laser engravings, generating G-code and controlling a Hanboost T1. Connect by USB, the T1's own Wi-Fi hotspot or a 2.4 GHz home Wi-Fi network. Wi-Fi jobs are uploaded to the T1's SD card so the machine can run them directly.

HanBurn is an independently developed application for the T1, with support for the observed GRBL-compatible controller protocol.

## Features

- USB serial G-code streaming and Wi-Fi job upload with live progress.
- Browse and preview existing T1 SD-card G-code inside the file picker, then run a confirmed file directly from the card.
- Local job history with outcome, elapsed time, recorded last-print dates and programmed settings.
- Save and reuse custom material power/speed presets.
- Review and export redacted diagnostics reports.
- One-time home Wi-Fi setup over USB and wireless reconnection after a T1 power cycle.
- A live **Connected / Not Connected** indicator and firmware version read from the printer.
- T1 Wi-Fi scanning with signal strength and network security information.
- Head movement, adjustable jog step, homing, hold, resume and job stop controls.
- An editable 55 × 55 mm design workspace for lines, rectangles, circles and text.
- Shape dimensions, position, borders, corners, fills and stroke thickness.
- Multiline text alignment, engravable emoji and symbol palette, copy and paste, 90° whole-design rotation, picture crop and ellipse mask.
- SVG import, picture engraving, material presets, G-code preview, save and load.
- A version number in the main window, with the T1-inspired Finder and Dock icon.

## Requirements and installation

- Intel or Apple Silicon Mac running macOS 13 or later.
- Hanboost T1 or compatible T1 Pro with SD card available for Wi-Fi jobs.
- A USB data cable for initial home Wi-Fi setup or USB serial operation.

1. Open the [project releases](https://github.com/kevgill-design/Hanburn/releases) and choose `HanBurn-0.3.9-Intel.zip` (Intel Macs) or `HanBurn-0.3.9-Apple-Silicon.zip` (Apple Silicon Macs).
2. Extract the ZIP and move `HanBurn.app` to your Applications folder.
3. Open HanBurn. The version number appears beside the name in the upper-left corner.
4. Allow local network access if macOS requests it.

The supplied build uses an ad-hoc signature and is not an Apple-notarized distribution. If macOS blocks launch and you trust the downloaded build, follow [Apple's instructions for opening an app](https://support.apple.com/en-gb/102445).

## Start engraving over home Wi-Fi

### One-time setup

1. Power on the T1 and connect its USB data port to your Mac. Leave the machine idle and disconnect any other controller application.
2. In HanBurn, click **Wi-Fi Setup…**. Select the T1's USB serial port and click **Check T1**.
3. Click **Scan networks** and choose a 2.4 GHz network detected by the T1, or enter its name (SSID) manually. Enter the password and click **Join network**.
4. When the T1 reports its new home-network IP address, click **Use address**.
5. Make sure your Mac is on the same home Wi-Fi network. Select **Wi-Fi** and click **Connect**. Wait for the green **Connected** badge.

HanBurn remembers the home-network address and port. The T1 stores its network credentials internally. HanBurn does not save the password. The initial USB setup accepts printable ASCII SSIDs and passwords without the GRBL real-time control characters `?`, `!` and `~`.

### Reconnect after turning the T1 off

The observed T1 firmware returns to hotspot (AP) mode when powered on, even if its home Wi-Fi credentials are saved.

1. Turn on the T1.
2. Join its `hanboost_…` hotspot using the Wi-Fi menu on your Mac.
3. In HanBurn, select **Wi-Fi** and click **Reconnect to home Wi-Fi…**, then **Reconnect**.
4. Return your Mac to its home Wi-Fi network if it does not switch automatically.
5. HanBurn checks for the T1's home-network address, reconnects and remembers a newly discovered address if necessary.

The initial USB setup does not have to be repeated. The reconnect procedure uses the credentials already stored on the T1. If the machine has already rejoined home Wi-Fi, the reconnect action can recognise it without restarting its radio.

If the T1 is slow to appear, use **Check home connection** after your Mac returns to its home network. If the device remains on its hotspot, rejoin the hotspot and retry. **Restore hotspot** in the USB Wi-Fi Setup screen is available for recovering the original AP mode.

### Direct hotspot or USB connection

To use the T1 directly without a home router, join its `hanboost_…` Wi-Fi hotspot. Choose **Wi-Fi**, enter `192.168.4.1` as the address and `8080` as the port, then click **Connect**. Internet access over the Mac's Wi-Fi connection may be temporarily unavailable while using the T1 hotspot.

For a wired connection, plug a USB data cable into the T1, choose **USB / Serial**, select the corresponding `/dev/cu.…` port and click **Connect**. Typical WCH USB serial devices appear as `/dev/cu.wchusbserial…`. Use the refresh button if the port is missing. Bluetooth serial is experimental.

## Machine controls

The badge at the top of the main window shows green **Connected** only when HanBurn has received a valid controller response, and red **Not Connected** if the connection is unavailable or no longer responding. A network socket opening by itself does not confirm a working printer connection.

| Control | Action |
| --- | --- |
| Step | Select a jog distance of 1, 5, 10 or 25 mm. |
| Arrow buttons | Jog the head on the X or Y axis at 500 mm/min. |
| Home | Send the controller's `$H` homing command. |
| Start job | Confirm machine position, then send or upload the loaded job. |
| Hold | Request a GRBL feed hold. |
| Resume | Resume a held job. |
| Stop job | Soft-reset the controller to stop an active job. |
| Recovery → Reset controller | Reinitialize the controller when no job is active. |

Check the machine's position and workpiece before running a job. HanBurn cannot reliably confirm that homing has completed, so the start prompt asks you to home or confirm positioning. Jobs use the current work zero.

Keep the laser attended throughout operation, follow the T1 manufacturer's operating instructions and use the machine's physical safety controls as needed. A lost Wi-Fi connection can leave an SD-card job running on the T1. Inspect the machine before reconnecting or retrying a job.

## Design workspace

Open **Design…** to create an engraving in the 55 × 55 mm work area.

| Tool | Editing options |
| --- | --- |
| Select | Move an object by dragging it, or resize using its blue handles. |
| Line | Start / end X and Y coordinates and thickness. |
| Rectangle | X, Y, width, height, border, corner style, fill and thickness. |
| Circle | X, Y, width, height, border, fill and thickness. |
| Text | Text, position, font, point size, bold, italic, underline and thickness. |

**Undo** and **Redo** step through design changes. **Delete selected** removes the selected object or imported SVG group. **Clear shapes** clears the drawn objects.

### Import artwork

- **Import SVG…** imports supported SVG paths and shapes as editable groups. Move the group or resize it using the blue handle.
- **Import picture…** loads an image. Select and position it on the work area, then adjust its width, conversion mode and resolution. Conversion modes include Grayscale, Dither and Outline.

### Materials and settings

Choose a **Material** preset to populate the feed rate and power. Adjust either setting to suit the actual material and engraving result; changing the setting switches the preset to Custom. The manufacturer provides starting values on the [Hanboost T1 support page](https://www.hanboost.com/pages/t1-start). Test the settings on an appropriate offcut.

### Save designs and G-code

- **Save design…** saves an editable `.json` design, including shapes, imported pictures and settings. Use **Open design…** to continue editing it later.
- **Generate & load G-code** converts the current design and loads the resulting job in the main window.
- **Save G-code…** exports a loaded job as an `.nc` file.
- **Open G-code…** loads an existing `.nc` file and displays a basic XY motion preview.

The main preview uses orange for engraving moves and dashed grey for rapid moves. Check that the complete job fits the T1's work area.

## How jobs run

In Wi-Fi mode, HanBurn uploads the complete G-code file via HTTP to the T1's SD card and sends its SD-start command over TCP. The progress indicator follows the controller's reported SD percentage and waits for the controller to become idle after the finish message.

USB mode sends individual G-code commands and waits for each controller acknowledgement before continuing. Both modes show elapsed time and an estimated time remaining.

In the controller console, **Commands** shows transmitted G-code and **All** includes the printer's responses. **Clear** only empties the visible console history.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| Not Connected after power-up | The T1 may be in hotspot mode; use Reconnect to home Wi-Fi. |
| Home-network address no longer responds | Check that both devices are on the same network. Run the reconnect procedure to rediscover the address. |
| No USB port | Check the cable supports data, the T1's USB data port is used, and the machine is powered on. Refresh the port list. |
| Start job is unavailable | Load or generate G-code, connect to the printer and wait for the controller to be ready. |
| A job stops or an acknowledgement is missing | Check the physical machine. Reconnect or use Recovery → Reset controller as appropriate. |
| Network setup fails | Check the 2.4 GHz network details; restore hotspot mode through USB Wi-Fi Setup if needed. |

## Automated macOS builds

[GitHub Actions](https://github.com/kevgill-design/Hanburn/actions) builds the Intel (`x86_64`) and Apple Silicon (`arm64`) applications on separate macOS runners. Successful main-branch and pull-request builds provide ZIP artifacts; a version tag such as `V0.4.0` publishes both ZIP files to its GitHub pre-release without overwriting any existing release assets. Update both version fields in `Info.plist` before tagging. To rebuild an existing tag and publish any missing asset, manually run **Build HanBurn for macOS** with the exact `release_tag` (for example `V0.3.9`). The original 0.3.9 tag is not changed; CI applies the narrowly scoped [Swift type-check compatibility patch](.github/patches/v0.3.9-swift-typecheck.patch) to that checkout. This only breaks up the original Bézier calculations into explicitly typed intermediate expressions.

## Build from source

Install Swift 6 and the macOS command line developer tools on an Apple Silicon Mac. From the repository root, run:

```sh
chmod +x build-app.sh
./build-app.sh
```

Swift Package Manager obtains ORSSerialPort using the checked-in `Package.swift` and `Package.resolved`. The script builds the native arm64 executable, creates `HanBurn.app`, adds the icon and bundle metadata, and ad-hoc signs the application. The generated app is in the repository root. If building from an iCloud-synced directory causes signing errors, build in a local, non-synced directory instead.

The source layout is:

```text
HanBurn/
  README.md
  Package.swift
  Package.resolved
  Info.plist
  build-app.sh
  Resources/
    HanBurn-T1.icns
    HanBurn-T1-icon.png
  Sources/LaserGRBLMac/
    LaserGRBLMacApp.swift
    ContentView.swift
    LaserModel.swift
    SerialConnection.swift
    WiFiConnection.swift
    T1NetworkSetup.swift
    T1HomeReconnect.swift
    DesignStudio.swift
    SVGDesignImporter.swift
  ORSSerialPort-LICENSE.txt
```

The displayed application version is read from `CFBundleShortVersionString` in `Info.plist`. Update the bundle's version fields when preparing a new release.

### T1 Wi-Fi protocol

HanBurn uses the local GRBL-compatible TCP port `8080`, the HTTP upload endpoint on port `80`, and the T1's SD-card execution command. Wi-Fi setup and reconnection use the supported ESP network settings commands. See [the protocol notes](docs/T1-WiFi-Protocol.md) for implementation details and observed behaviour.

The Wi-Fi controller protocol is unencrypted and intended for a trusted local network.

### License

HanBurn is distributed under the GNU General Public License, version 3. See [LICENSE](LICENSE).

### Third-party software

HanBurn uses [ORSSerialPort](https://github.com/armadsen/ORSSerialPort) for macOS USB serial communication. Its license is included in `ORSSerialPort-LICENSE.txt` and in built application bundles.

## What's new in 0.3.5

- Step and Home are aligned with their corresponding jog-control rows.
- The design inspector has matching label and field typography, consistent numeric columns and tidier geometry and style controls.
- The console view selector fits without wrapping its label.

## What’s new in 0.3.6

- Show the T1 firmware version in the connection status and Wi-Fi Setup.
- Scan nearby 2.4 GHz Wi-Fi networks from Wi-Fi Setup, with signal strength and security information. Manual SSID entry remains available.
- Browse and preview SD card jobs for repeat engraving.
- Align text, add engravable symbols, rotate the entire design, crop and mask pictures, and copy/paste design objects.

### SD card repeat jobs

With the T1 connected over Wi-Fi and idle, select **SD card…**, choose a G-code file and click **Load preview**. The main window shows the downloaded G-code preview and SD card filename. **Start job** uses the normal position confirmation, and verifies that the file on the card still matches the preview before starting it directly. No repeat job is started by selecting or previewing a file. The picker supports root-level `.nc`, `.gcode` and `.gc` files with simple ASCII filenames.

### Design tools

- Select a text object to edit its content and set **Left**, **Centre** or **Right** alignment relative to its text anchor. New text can contain multiple lines and emoji-style symbols from the **Emoji & symbols** menu.
- Use the two rotation buttons to turn the whole 55 × 55 mm design clockwise or anticlockwise by 90 degrees around the centre of the work area. The design preview and generated G-code use the same rotation. Object coordinates in the inspector refer to the design’s local coordinate system.
- Select an object or SVG group and use **Copy** and **Paste** to duplicate it. Picture copy and paste are also supported where the design has an empty picture slot.
- Import a picture and use **Crop / mask…** to trim any side or apply an elliptical mask. Undo restores the previous picture.

## What’s new in 0.3.7

- Saving G-code updates the job filename displayed in the main window after the file has been written successfully. The preview continues to show the saved job. Saving a selected SD card job creates a local G-code copy.

## What's new in 0.3.8

- **Custom material presets:** set power and feed rate, click **Save / manage presets…** in the designer and save a name. Select saved presets in the Material menu. Update or remove them in the preset manager. Presets are stored on this Mac.
- **SD card browser:** selecting a file automatically downloads its G-code for an in-dialog preview. The T1's file date is shown when available. HanBurn shows the last confirmed print of the same SD filename and content from its own job records. The tested V1.0.6 firmware supplied empty date fields for all existing files.
- **Job history:** open **History…** beside the machine controls to review jobs started through HanBurn, including outcomes, dates, recorded duration and programmed peak S / maximum F values. A USB stream is recorded as commands acknowledged. Confirmed SD completion requires a completion message followed by idle status. A stopped or interrupted job is recorded separately. Total finished job time is recorded elapsed time, and the T1 does not expose cumulative laser-on lifetime.
- **Diagnostics:** choose **Tools → Diagnostics…**, review the report and save a text file for troubleshooting. On an idle Wi-Fi connection, HanBurn also reads technical controller statistics through ESP420. Reports exclude credentials, device and network addresses, filenames and G-code content.

## What’s new in 0.3.9

- Closing the final window quits HanBurn when no job is active. During an active job, HanBurn retains the controller connection and the Dock icon can reopen the main window.
