# Hanboost T1 Wi-Fi protocol

HanBurn implements the local network protocol observed during successful engraving jobs with the T1's official mobile app and subsequent testing on the printer. The controller identifies itself as a THMG GRBL-compatible machine; the ESP commands used by the device are compatible with the observed MKS-style networking interface.

## Network endpoints

| Service | Default address / port | Purpose |
| --- | --- | --- |
| T1 hotspot | `192.168.4.1` | Direct access-point connection |
| GRBL TCP | `8080` | ASCII controller commands and status responses |
| HTTP | `80` | Uploading G-code files to the SD card |

On a home network, the T1 can receive an address from DHCP. `mks_grbl.local` is the observed mDNS hostname in station mode; HanBurn also checks the previously saved address.

## TCP commands and status

Normal commands are ASCII, terminated with LF. GRBL real-time status requests use the bare `?` byte without a line ending. Examples:

```text
?                         (one byte, no line ending)
M5\n                      (laser off)
$H\n                      (home)
```

Example controller responses:

```text
<Idle|WPos:0.000,0.000,0.000|FS:0,0>\r\n
ok\r\n
```

HanBurn polls approximately every two seconds while idle and every 250 ms during an active SD job. It marks the printer connected only after receiving a recognised GRBL response.

## File upload and execution

1. POST to `http://<t1-address>/upload` with `Content-Type: multipart/form-data` and a unique boundary.
2. Supply `path` with the value `/`.
3. Supply a field named `/<filename>S` containing the G-code file's exact byte length.
4. Attach the G-code under `myfile[]` with filename `<filename>` and MIME type `application/octet-stream`.
5. Verify the HTTP 200 JSON response has `status: "Ok"` and the new filename in its file listing before executing it.

After upload, send the SD start command on TCP port 8080. It is LF-terminated:

```text
[ESP220]/<filename>\n
```

The controller reports the SD percentage and file path in its status messages:

```text
<Run|WPos:0.984,1.894,0.000|FS:1127,0|SD:6.88,/<filename>>\r\n
```

`SD Print Finish!\n` is followed by additional Run reports until final movements finish. HanBurn waits for the finish indication and an Idle status without an active SD file before reporting the job complete. The original capture contained 1,000 G-code lines, uploaded as one file rather than streamed line by line over TCP.

## Home Wi-Fi configuration

The following ESP settings have been observed or successfully exercised with the T1. They must be used only while the controller is idle.

| Command | Function |
| --- | --- |
| `$I` | Read controller and active network information |
| `[ESP110]` | Read configured radio mode |
| `[ESP100]` | Read saved station SSID |
| `[ESP410]` | Scan nearby Wi-Fi networks (`AP_LIST` JSON response) |
| `[ESP111]` | Read the current IP address |
| `[ESP102]` | Read the station address mode |
| `[ESP131]` | Read the configured GRBL TCP port |
| `$ESP100=<ssid>` | Set station SSID during initial USB setup |
| `$ESP101=<password>` | Set station password during initial USB setup |
| `$ESP102=DHCP` | Use automatic IP address assignment |
| `$ESP110=STA` | Select station (home network) mode |
| `$ESP110=AP` | Select the original hotspot mode |
| `[ESP115]ON` | Apply the saved radio configuration |

On the tested T1, a power cycle restored AP mode but retained the home-network credentials. HanBurn's reconnect feature connects to the T1 hotspot, verifies controller identity and idle status, selects STA and restarts the radio. The hotspot TCP connection then closes. HanBurn checks the previously known home-network address and mDNS hostname until it receives a confirmed station-mode response. It does not transmit the password again.

## Implementation

- `WiFiConnection.swift`: TCP transport and HTTP multipart SD uploads.
- `T1NetworkSetup.swift`: one-time credential configuration and hotspot recovery over USB.
- `T1HomeReconnect.swift`: idle-state verification, radio-mode switching and home-network rediscovery over Wi-Fi.
- `LaserModel.swift`: job control, acknowledged USB streaming, SD progress and printer connection monitoring.

The protocol runs in cleartext on a local network. A connection may disappear while the controller continues using the SD card, so loss of connectivity should not be interpreted as proof that the physical machine has stopped.

The controller’s `$I` response contains its vendor firmware version (for example, `[V1.0.6(8M.H35.20261006)]`) as well as the GRBL build identifier. HanBurn reads this information on an idle connection and in USB Wi-Fi Setup. The Wi-Fi scan command returns JSON containing `AP_LIST`, with `SSID`, `SIGNAL` (percentage) and `IS_PROTECTED` (0 or 1) fields. An asynchronous scan can initially return an empty list.

For repeat jobs, the installed V1.0.6 firmware returned a JSON SD listing from `GET /upload?action=list&filename=all&path=/`. Existing G-code files downloaded successfully via `GET /SD/<filename>`; `[ESP210]` also lists SD files via the TCP controller connection. HanBurn checks file bytes again before issuing the existing `[ESP220]/<filename>` execution command. The root web page is the ESP3D tool page for internal flash filesystem management (`/files`) and firmware updates (`/updatefw`).

On the tested V1.0.6 T1, the SD listing provides a `datetime` field but every existing file returned an empty value. HanBurn records its own confirmed SD job completion dates and matches the filename and SHA-256 of the file contents. The read-only `[ESP420]` controller diagnostic report contains CPU temperature, memory, radio state and other technical information, but no cumulative laser-on or engraving lifetime field.
