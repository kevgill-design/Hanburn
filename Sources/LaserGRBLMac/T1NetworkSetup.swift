import SwiftUI

private enum NetworkSetupError: LocalizedError {
    case disconnected, nonIdle, unrecognized, rejected(String), timedOut(String), invalidNetwork

    var errorDescription: String? {
        switch self {
        case .disconnected: "The USB connection is unavailable. Check the cable and reconnect."
        case .nonIdle: "The T1 must be idle before changing its Wi-Fi configuration."
        case .unrecognized: "This controller did not identify itself as a compatible Hanboost T1."
        case .rejected(let label): "The T1 rejected the \(label) command."
        case .timedOut(let label): "The T1 did not acknowledge \(label)."
        case .invalidNetwork: "The T1 did not obtain a confirmed network address."
        }
    }
}

@MainActor
final class T1NetworkSetup: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var checked = false
    @Published private(set) var activeMode = ""
    @Published private(set) var address = ""
    @Published private(set) var tcpPort = "8080"
    @Published private(set) var firmwareVersion: String?
    @Published private(set) var networks: [T1WiFiNetwork] = []
    @Published private(set) var status = "Connect the idle T1 to the Mac using its USB data port."
    @Published var ssid = ""
    @Published var password = ""
    @Published private(set) var ports: [String] = []
    @Published var selectedPort = "" {
        didSet { if oldValue != selectedPort { close() } }
    }

    private let serial = SerialConnection()
    private var buffer = ""
    private var usbOpen = false
    private var ipMode = ""

    init() {
        serial.onText = { [weak self] text in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.usbOpen else { return }
                self.buffer = String((self.buffer + text).suffix(32768))
            }
        }
        serial.onDisconnect = { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                self?.usbOpen = false
                self?.checked = false
                self?.status = "USB disconnected. Reconnect the T1 to check its Wi-Fi settings."
            }
        }
    }

    var inputError: String? {
        guard (1...32).contains(ssid.utf8.count) else { return "Enter the network name (1–32 bytes)." }
        guard password.isEmpty || (8...63).contains(password.utf8.count) else {
            return "Enter a Wi-Fi password of 8–63 bytes, or leave it empty for an open network."
        }
        // GRBL intercepts these realtime characters even inside USB setting commands.
        // Never send credentials that could issue a hold, resume or status request.
        let realtime = Set("?!~".utf8)
        let invalid = (ssid + password).utf8.contains { $0 < 32 || $0 > 126 || realtime.contains($0) }
        if invalid { return "USB setup cannot send ?, !, ~, non-ASCII or control characters safely." }
        return nil
    }

    func refreshPorts() {
        ports = SerialConnection.availablePorts().filter { $0.localizedCaseInsensitiveContains("usb") }
        if !ports.contains(selectedPort) { selectedPort = ports.first ?? "" }
    }

    func check(port: String) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        close()
        status = "Checking the T1 over USB…"
        do {
            guard !port.isEmpty else { throw NetworkSetupError.disconnected }
            try serial.open(path: port)
            usbOpen = true
            try await Task.sleep(for: .seconds(1))
            try await requireIdle()
            try await readNetwork()
            checked = true
            status = "T1 detected. Current Wi-Fi mode: \(activeMode)."
        } catch {
            close()
            status = error.localizedDescription
        }
    }

    func scanNetworks() async {
        guard checked, !busy else { return }
        busy = true
        defer { busy = false }
        networks = []
        status = "Scanning for 2.4 GHz Wi-Fi networks…"
        do {
            try await requireIdle()
            // ESP410 may return an empty AP_LIST while an asynchronous scan runs.
            for attempt in 0..<6 {
                if attempt > 0 { try await Task.sleep(for: .seconds(1.5)) }
                let reply = try await command("[ESP410]", label: "Wi-Fi scan", timeout: 10)
                let results = try T1ControllerInfo.wifiNetworks(in: reply)
                if !results.isEmpty {
                    networks = results
                    status = "Found \(results.count) Wi-Fi networks. Select one or enter the name yourself."
                    return
                }
            }
            status = "No Wi-Fi networks found. Try scanning again or enter the name manually."
        } catch {
            status = "Wi-Fi scan unavailable. \(error.localizedDescription) You can enter the network name manually."
        }
    }

    func selectNetwork(_ network: T1WiFiNetwork) {
        if ssid != network.ssid { password = "" }
        ssid = network.ssid
    }

    func joinNetwork() async {
        guard checked, !busy, inputError == nil else { return }
        busy = true
        defer { busy = false; password = "" }
        let network = ssid
        let secret = password
        password = ""
        let previousMode = activeMode
        do {
            try await requireIdle()
            status = "Saving network details to the T1…"
            _ = try await command("$ESP100=" + network, label: "network name")
            _ = try await command("$ESP101=" + secret, label: "network password")
            let saved = try await readSetting("ESP100")
            guard saved == network else { throw NetworkSetupError.rejected("network name verification") }
            if ipMode != "DHCP" { _ = try await command("$ESP102=DHCP", label: "automatic IP address") }
            _ = try await command("$ESP110=STA", label: "station mode")
            status = "Connecting the T1 to your router. This may take up to 30 seconds…"
            try await restartRadio()
            try await readNetwork()
            guard activeMode == "STA", validAddress else { throw NetworkSetupError.invalidNetwork }
            status = "Connected to home Wi-Fi at \(address). Use this address in HanBurn."
        } catch {
            let reason = error.localizedDescription
            if previousMode == "AP", usbOpen {
                status = "Could not join the network. Restoring the T1 hotspot…"
                do {
                    try await restoreAccessPoint()
                    status = reason + " The original hotspot is active again."
                } catch {
                    checked = false
                    status = reason + " Check the USB connection and use Restore hotspot to recover."
                }
            } else {
                checked = false
                status = reason + " Check the T1 over USB again, then restore its hotspot if needed."
            }
        }
    }

    func restoreHotspot() async {
        guard checked, !busy else { return }
        busy = true
        defer { busy = false; password = "" }
        do {
            status = "Restoring the T1's original hotspot…"
            try await restoreAccessPoint()
            status = "Hotspot active at \(address). Join the T1 Wi-Fi network on your Mac."
        } catch {
            checked = false
            status = error.localizedDescription + " Check the T1 again over USB."
        }
    }

    private func restoreAccessPoint() async throws {
        try await requireIdle()
        _ = try await command("$ESP110=AP", label: "hotspot mode")
        try await restartRadio()
        try await readNetwork()
        guard activeMode == "AP", validAddress else { throw NetworkSetupError.invalidNetwork }
        checked = true
    }

    private func restartRadio() async throws {
        // ESP115 applies the saved radio mode without resetting GRBL or moving the laser.
        _ = try await command("[ESP115]ON", label: "Wi-Fi restart", timeout: 40)
        try await Task.sleep(for: .milliseconds(500))
    }

    private func readNetwork() async throws {
        let identity = try await command("$I", label: "controller identification")
        guard Self.isT1Identity(identity) else {
            throw NetworkSetupError.unrecognized
        }
        firmwareVersion = T1ControllerInfo.firmwareVersion(in: identity)
        _ = try await readSetting("ESP110")
        ipMode = try await readSetting("ESP102")
        let port = try await readSetting("ESP131")
        guard let parsedPort = UInt16(port), parsedPort > 0 else { throw NetworkSetupError.unrecognized }
        let ipReply = try await command("[ESP111]", label: "network address")
        let reportedIP = ipReply.split(whereSeparator: \.isNewline).map(String.init).first(where: Self.isIPv4) ?? ""
        // The T1 can report both STA and AP after a radio restart. A disconnected
        // STA interface with 0.0.0.0 is not evidence that it joined the router.
        let station = Self.interfaceAddress(in: identity, mode: "STA")
        let hotspot = Self.interfaceAddress(in: identity, mode: "AP")
        if let station, station != "0.0.0.0" {
            activeMode = "STA"
            address = station
        } else if let hotspot, hotspot != "0.0.0.0" {
            activeMode = "AP"
            address = hotspot
        } else if reportedIP == "192.168.4.1" {
            activeMode = "AP"
            address = reportedIP
        } else {
            activeMode = "Offline"
            address = ""
        }
        tcpPort = port
    }

    static func isT1Identity(_ identity: String) -> Bool {
        identity.contains("THMG L1 MINI") || identity.contains("THMG LS WIFI")
            || identity.localizedCaseInsensitiveContains("hanboost")
    }

    static func interfaceAddress(in identity: String, mode: String) -> String? {
        for row in identity.split(whereSeparator: \.isNewline) where row.contains("Mode=\(mode):") {
            guard let ipStart = row.range(of: ":IP=", options: .backwards),
                  let ipEnd = row.range(of: ":MAC=", options: .backwards), ipStart.upperBound < ipEnd.lowerBound else { continue }
            let ip = String(row[ipStart.upperBound..<ipEnd.lowerBound])
            if isIPv4(ip) { return ip }
        }
        return nil
    }

    private static func isIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    var validAddress: Bool { Self.isIPv4(address) && address != "0.0.0.0" }

    private func readSetting(_ setting: String) async throws -> String {
        let reply = try await command("[\(setting)]", label: setting)
        let prefix = "$\(setting)="
        guard let row = reply.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(prefix) }) else {
            throw NetworkSetupError.unrecognized
        }
        return String(row.dropFirst(prefix.count))
    }

    private func requireIdle() async throws {
        for _ in 0..<3 {
            try send("?")
            let deadline = Date().addingTimeInterval(2)
            while Date() < deadline {
                guard usbOpen else { throw NetworkSetupError.disconnected }
                if let report = buffer.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("<") && $0.hasSuffix(">") }) {
                    guard report.hasPrefix("<Idle|") && !report.contains("|SD:") else { throw NetworkSetupError.nonIdle }
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        throw NetworkSetupError.timedOut("idle status")
    }

    private func send(_ text: String) throws {
        guard usbOpen else { throw NetworkSetupError.disconnected }
        buffer = ""
        var failed = false
        serial.write(text) { _, error in failed = error != nil }
        if failed { throw NetworkSetupError.disconnected }
    }

    private func command(_ text: String, label: String, timeout: Double = 5) async throws -> String {
        try send(text + "\n")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            guard usbOpen else { throw NetworkSetupError.disconnected }
            if let last = buffer.lastIndex(where: \.isNewline) {
                let complete = String(buffer[...last])
                let rows = complete.split(whereSeparator: \.isNewline)
                if rows.contains(where: { $0.lowercased().hasPrefix("error:") || $0.lowercased().hasPrefix("alarm:") }) {
                    throw NetworkSetupError.rejected(label)
                }
                if rows.contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == "ok" }) {
                    return complete
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw NetworkSetupError.timedOut(label)
    }

    func close() {
        usbOpen = false
        checked = false
        firmwareVersion = nil
        networks = []
        buffer = ""
        serial.close()
    }
}

struct T1NetworkSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var setup = T1NetworkSetup()
    let onUseAddress: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("T1 Wi-Fi Setup", systemImage: "wifi").font(.title2.bold())
            Text("Connect the T1 to your Mac by USB. Its Wi-Fi settings can be changed while the laser is idle.")
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Picker("USB port", selection: $setup.selectedPort) {
                    if setup.ports.isEmpty { Text("No USB serial ports").tag("") }
                    ForEach(setup.ports, id: \.self) { Text($0).tag($0) }
                }.disabled(setup.busy)
                Button { setup.refreshPorts() } label: { Image(systemName: "arrow.clockwise") }.help("Refresh USB ports").disabled(setup.busy)
                Button("Check T1") { Task { await setup.check(port: setup.selectedPort) } }
                    .disabled(setup.busy || setup.selectedPort.isEmpty)
            }
            if setup.checked {
                GroupBox("Current connection") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(setup.activeMode == "STA" ? "Home network (STA)" : setup.activeMode == "AP" ? "T1 hotspot (AP)" : "Wi-Fi offline", systemImage: "wifi")
                            Spacer()
                            Text("\(setup.address):\(setup.tcpPort)").monospacedDigit().textSelection(.enabled)
                        }
                        HStack {
                            Text("Firmware").foregroundStyle(.secondary)
                            Spacer()
                            Text(setup.firmwareVersion ?? "Unavailable").monospacedDigit().textSelection(.enabled)
                        }.font(.callout)
                    }.padding(.vertical, 4)
                }
            }
            GroupBox("Join your home Wi-Fi") {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(spacing: 8) {
                        Button { Task { await setup.scanNetworks() } } label: {
                            Label("Scan networks", systemImage: "wifi")
                        }.disabled(!setup.checked || setup.busy)
                        if !setup.networks.isEmpty {
                            Menu("Choose network…") {
                                ForEach(setup.networks) { network in
                                    Button {
                                        setup.selectNetwork(network)
                                    } label: {
                                        Text(network.ssid + (network.description.isEmpty ? "" : " — " + network.description))
                                    }
                                }
                            }
                        }
                        Spacer()
                    }
                    TextField("Network name (SSID)", text: $setup.ssid)
                    SecureField("Wi-Fi password", text: $setup.password)
                    Text("Use a 2.4 GHz Wi-Fi network. The password is sent to the T1 and is not saved in HanBurn.")
                        .font(.caption).foregroundStyle(.secondary)
                    if setup.checked, let error = setup.inputError, !setup.ssid.isEmpty {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                    Button("Join network") { Task { await setup.joinNetwork() } }
                        .buttonStyle(.borderedProminent).disabled(!setup.checked || setup.busy || setup.inputError != nil)
                }.padding(.vertical, 4)
            }.disabled(setup.busy)
            HStack(alignment: .top) {
                if setup.busy { ProgressView().controlSize(.small) }
                Text(setup.status).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button("Restore hotspot") { Task { await setup.restoreHotspot() } }.disabled(!setup.checked || setup.busy)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(setup.busy)
                Button("Use address") {
                    onUseAddress(setup.address, setup.tcpPort)
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(!setup.checked || !setup.validAddress || setup.busy)
            }
        }
        .padding(24).frame(width: 530)
        .onAppear { setup.refreshPorts() }
        .onDisappear { setup.password = ""; setup.close() }
        .interactiveDismissDisabled(setup.busy)
    }
}
