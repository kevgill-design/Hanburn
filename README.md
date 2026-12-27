# Hanboost
A Mac app to control the Hanboost T1 laser printer.

Works on Apple Silicon Macs using a USB interface.

# HanBurn

HanBurn is a native macOS app for preparing and sending G-code to a GRBL laser controller. It was built for Apple Silicon and has been used with the Hanboost T1.

## Install and open

1. Move `HanBurn.app` to Applications or another folder you use for apps.
2. Open HanBurn. If macOS blocks the first launch, Control-click the app, choose **Open**, then confirm **Open**.

The app requires macOS 13 or newer. The zip contains an ad-hoc signed app and is intended for local use.

## Connect to the laser

1. Connect the T1 to the Mac with a USB data cable. Use the T1's upper USB-C port.
2. In **Serial port**, choose the port that appeared when you plugged in the machine. USB serial ports often start with `/dev/cu.`; a WCH/CH341 adapter may show as `/dev/cu.wchusbserial…`.
3. Click **Connect** and wait for a GRBL startup banner or status response. The app enables **Start job** once it has heard from the controller.

If no port appears, click the refresh button beside the port menu, then check the cable, machine port, and macOS USB connection. Hanboost's Bluetooth serial interface is not documented, so Bluetooth support is experimental. USB is the recommended connection.

## Design a job

Click **Design…** to open the 55 × 55 mm workspace. Choose a tool icon, then draw on the grid. Choose the arrow/select tool to select an object. Drag the object to move it; drag a blue handle to resize it. Selected objects can also be edited numerically in the left panel.

- **Lines:** edit the start and end X/Y coordinates and line thickness.
- **Rectangles and circles:** edit position, width, height, thickness, border style, and fill. Rectangles also have corner styles.
- **Text:** enter the text and set its font, point size, bold, italic, and underline options.
- **Undo / Redo:** step backward or forward through recent additions and edits.
- **Import SVG…:** supported SVG vectors and text are imported as a selectable group. Select the group to move it or drag its corner handle to scale it.
- **Import picture…:** select the picture and drag it to place it. Use the X/Y fields and width slider for precise placement and sizing. Choose Grayscale, Dither, or Outline conversion and adjust resolution, power, and feed rate.

The orange preview shows cut or engraving paths; gray dashed lines show rapid moves. Check the complete design and keep it inside the 55 × 55 mm area. Click **Generate & load G-code** to return to the main window. This loads the job in HanBurn but does not save a file. Use **Save G-code…** in the main window to save it as `.nc`. Use **Save design…** in the design workspace to save an editable JSON project, which can be reopened with **Open design…**.

## Open and run G-code

1. Click **Open G-code…** and select a `.nc` G-code file. HanBurn loads the file, previews basic XY G0/G1 moves, and shows the command count.
2. Review the preview, job settings, and machine position. HanBurn does not automatically home the machine; jobs use the controller's current work zero.
3. Make sure the workpiece is secured, the laser is configured safely, and the emergency stop is accessible. Keep the machine attended throughout the job.
4. Click **Start job**. HanBurn sends one command at a time and waits for a controller acknowledgement before sending the next. The progress display shows elapsed time and an estimated time remaining; the estimate adjusts as acknowledgements arrive and learns from completed jobs.

Use **Hold** to request a feed hold, **Resume** to continue, and **Reset controller** to soft-reset GRBL. A reset or lost acknowledgement stops the stream; reconnect or reset and confirm the controller is ready before trying again. **Home** sends the controller's `$H` command, if homing is supported and configured on the machine. Jog buttons move by the selected step size.

## Controller console

The **Commands** view shows sent G-code lines. Choose **All** to see controller responses and status messages as well. **Clear** clears the displayed console history; it does not send a command to the laser.

## Build from source

On an Apple Silicon Mac with Swift and Xcode command line tools installed, run:

```sh
./build-app.sh
```

The script builds `HanBurn.app` in this folder. The serial library's license is included in the app bundle.


