import SwiftUI

private enum HomeReconnectError: LocalizedError {
    case hotspotUnavailable, controllerUnrecognized, machineNotIdle, noSavedNetwork, commandRejected

    var errorDescription: String? {
        switch self {
        case .hotspotUnavailable: "Couldn't reach the T1 hotspot. Join the hanboost_… Wi-Fi network in your Mac's Wi-Fi menu, then try again."
        case .controllerUnrecognized: "The hotspot did not identify itself as a Hanboost T1. Check the selected Wi-Fi network."
        case .machineNotIdle: "The T1 must be idle before changing its Wi-Fi connection."
        case .noSavedNetwork: "No home Wi-Fi network is saved on the T1. Use Wi-Fi Setup over USB once to configure it."
        case .commandRejected: "The T1 did not acknowledge the network mode command. Check the hotspot connection and retry."
        }
    }
}

@MainActor
final class T1HomeReconnect: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var status = "After powering on the T1, join its hanboost_… hotspot on your Mac, then reconnect."
    @Published private(set) var resultAddress: String?
    @Published private(set) var resultPort = "8080"
    @Published private(set) var waitingForHome = false

    private let socket = WiFiConnection()
    private let hotspotHost: String
    private let hotspotPort: UInt16
    private var open = false
    private var connectionEnded = false
    private var buffer = ""
    private var expectedSSID: String?

    init(hotspotHost: String = "192.168.4.1", hotspotPort: UInt16 = 8080) {
        self.hotspotHost = hotspotHost
        self.hotspotPort = hotspotPort
        socket.onReady = { [weak self] in self?.open = true }
        socket.onDisconnect = { [weak self] _ in
            self?.open = false
            self?.connectionEnded = true
        }
        socket.onText = { [weak self] text in
            guard let self else { return }
            self.buffer = String((self.buffer + text).suffix(32768))
        }
    }

    func reconnect(savedHost: String, savedPort: String) async {
        guard !busy else { return }
        busy = true
        resultAddress = nil
        waitingForHome = false
        expectedSSID = nil
        defer { close(); busy = false }
        let port = UInt16(savedPort).flatMap { $0 > 0 ? $0 : nil } ?? hotspotPort

        // A normal reboot may already have rejoined the router; test that first.
        status = "Checking the saved home network address…"
        if let address = await probeHome(savedHost, port: port) {
            confirmed(address: address, port: port)
            return
        }

        do {
            status = "Connecting to the T1 hotspot…"
            guard await connect(host: hotspotHost, port: hotspotPort, timeout: 5) else {
                throw HomeReconnectError.hotspotUnavailable
            }
            guard let identity = await command("$I"), T1NetworkSetup.isT1Identity(identity),
                  T1NetworkSetup.interfaceAddress(in: identity, mode: "AP") == hotspotHost else {
                throw HomeReconnectError.controllerUnrecognized
            }
            guard await idle() else { throw HomeReconnectError.machineNotIdle }
            guard let network = await savedSSID(), !network.isEmpty, network != "hanboost_" else {
                throw HomeReconnectError.noSavedNetwork
            }
            expectedSSID = network
            guard await command("$ESP110=STA") != nil else { throw HomeReconnectError.commandRejected }

            // Switching the radio tears down this TCP session and the hotspot.
            // Do not expect an acknowledgement on the old connection.
            waitingForHome = true
            status = "Joining the saved home Wi-Fi. Return your Mac to your home network if it doesn't reconnect automatically."
            socket.write("[ESP115]ON\n")
            try? await Task.sleep(for: .seconds(1))
            close()
            await waitForHome(savedHost: savedHost, port: port)
        } catch {
            status = error.localizedDescription
        }
    }

    func checkHome(savedHost: String, savedPort: String) async {
        guard !busy else { return }
        busy = true
        resultAddress = nil
        defer { close(); busy = false }
        let port = UInt16(savedPort).flatMap { $0 > 0 ? $0 : nil } ?? hotspotPort
        waitingForHome = true
        status = "Checking for the T1 on your home network…"
        await waitForHome(savedHost: savedHost, port: port)
    }

    private func waitForHome(savedHost: String, port: UInt16) async {
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline, !Task.isCancelled {
            if let address = await probeHome(savedHost, port: port) {
                confirmed(address: address, port: port)
                return
            }
            // The T1 advertises this mDNS name when it joins a router.
            if let address = await probeHome("mks_grbl.local", port: port) {
                confirmed(address: address, port: port)
                return
            }
            try? await Task.sleep(for: .seconds(1))
        }
        status = "The T1 hasn't responded on home Wi-Fi yet. Make sure your Mac has returned to your home network, then choose Check home connection. If the T1's hotspot is still visible, join it and retry."
    }

    private func confirmed(address: String, port: UInt16) {
        close()
        resultAddress = address
        resultPort = String(port)
        waitingForHome = false
        status = "T1 connected to home Wi-Fi at \(address)."
    }

    private func probeHome(_ host: String, port: UInt16) async -> String? {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, host != "192.168.4.1" else { return nil }
        defer { close() }
        guard await connect(host: host, port: port, timeout: 2),
              let identity = await command("$I", timeout: 2),
              T1NetworkSetup.isT1Identity(identity),
              let address = T1NetworkSetup.interfaceAddress(in: identity, mode: "STA"),
              address != "0.0.0.0", address != "192.168.4.1" else { return nil }
        if let expectedSSID, await savedSSID() != expectedSSID { return nil }
        return address
    }

    private func connect(host: String, port: UInt16, timeout: Double) async -> Bool {
        close()
        connectionEnded = false
        socket.open(host: host, port: port)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !Task.isCancelled {
            if open { return true }
            if connectionEnded { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        close()
        return false
    }

    private func idle() async -> Bool {
        guard open else { return false }
        buffer = ""
        socket.write("?")
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, open, !Task.isCancelled {
            if let row = buffer.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("<") && $0.hasSuffix(">") }) {
                return row.hasPrefix("<Idle|") && !row.contains("|SD:")
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private func savedSSID() async -> String? {
        guard let reply = await command("[ESP100]") else { return nil }
        return reply.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("$ESP100=") }).map { String($0.dropFirst(8)) }
    }

    private func command(_ command: String, timeout: Double = 3) async -> String? {
        guard open else { return nil }
        buffer = ""
        socket.write(command + "\n")
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, open, !Task.isCancelled {
            if let last = buffer.lastIndex(where: \.isNewline) {
                let complete = String(buffer[...last])
                let rows = complete.split(whereSeparator: \.isNewline)
                if rows.contains(where: { $0.lowercased().hasPrefix("error:") || $0.lowercased().hasPrefix("alarm:") }) { return nil }
                if rows.contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased() == "ok" }) { return complete }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    private func close() {
        socket.close()
        open = false
        buffer = ""
    }
}

struct T1HomeReconnectView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var reconnect = T1HomeReconnect()
    let savedHost: String
    let savedPort: String
    let onConnected: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Reconnect to home Wi-Fi", systemImage: "wifi").font(.title2.bold())
            Text("The T1 starts in hotspot mode after power-up. HanBurn can reactivate your saved home network without USB or entering the password again.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GroupBox("After powering on the T1") {
                VStack(alignment: .leading, spacing: 9) {
                    Label("Join the T1's hanboost_… network in your Mac's Wi-Fi menu.", systemImage: "1.circle")
                    Label("Click Reconnect below.", systemImage: "2.circle")
                    Label("Return your Mac to your home Wi-Fi if needed. HanBurn will check for the T1's address.", systemImage: "3.circle")
                }.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
            }
            HStack(alignment: .top) {
                if reconnect.busy { ProgressView().controlSize(.small) }
                Text(reconnect.status).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(reconnect.busy)
                Spacer()
                if reconnect.waitingForHome {
                    Button("Check home connection") {
                        Task { await reconnect.checkHome(savedHost: savedHost, savedPort: savedPort); finishIfConnected() }
                    }.disabled(reconnect.busy)
                }
                Button("Reconnect") {
                    Task { await reconnect.reconnect(savedHost: savedHost, savedPort: savedPort); finishIfConnected() }
                }.buttonStyle(.borderedProminent).disabled(reconnect.busy)
            }
        }
        .padding(24).frame(width: 530)
        .interactiveDismissDisabled(reconnect.busy)
    }

    private func finishIfConnected() {
        guard let address = reconnect.resultAddress else { return }
        onConnected(address, reconnect.resultPort)
        dismiss()
    }
}
