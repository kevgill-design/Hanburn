import Foundation
import Combine
import AppKit
import UniformTypeIdentifiers

struct Motion: Identifiable {
    let id: Int
    let x: Double
    let y: Double
    let rapid: Bool
}

enum ConsoleDisplayMode: String, CaseIterable, Identifiable {
    case commands = "Commands"
    case all = "All"
    var id: String { rawValue }
}

enum ConnectionMode: String, CaseIterable, Identifiable {
    case usb = "USB / Serial"
    case wifi = "Wi-Fi"
    var id: String { rawValue }
}

enum GCodeTimeEstimator {
    static func estimate(_ lines: [String], rapidFeedMMPerMinute: Double = 3000, commandOverhead: Double = 0.42) -> Double {
        var x = 0.0, y = 0.0
        var feed = 300.0
        var unitScale = 1.0
        var absolute = true
        var motionMode: String?
        var seconds = 0.0
        var commandCount = 0
        for rawLine in lines {
            let code = rawLine.split(separator: ";", maxSplits: 1).first.map(String.init)?.uppercased() ?? ""
            if !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { commandCount += 1 }
            var targetX: Double?, targetY: Double?
            for tokenSlice in code.split(whereSeparator: \.isWhitespace) {
                let token = String(tokenSlice)
                if token == "G20" { unitScale = 25.4 }
                else if token == "G21" { unitScale = 1 }
                else if token == "G90" { absolute = true }
                else if token == "G91" { absolute = false }
                else if token == "G0" || token == "G00" { motionMode = "G0" }
                else if token == "G1" || token == "G01" { motionMode = "G1" }
                else if token.hasPrefix("F"), let value = Double(token.dropFirst()) { feed = max(1, value * unitScale) }
                else if token.hasPrefix("X"), let value = Double(token.dropFirst()) { targetX = value * unitScale }
                else if token.hasPrefix("Y"), let value = Double(token.dropFirst()) { targetY = value * unitScale }
            }
            guard let mode = motionMode, targetX != nil || targetY != nil else { continue }
            let nextX = targetX.map { absolute ? $0 : x + $0 } ?? x
            let nextY = targetY.map { absolute ? $0 : y + $0 } ?? y
            let distance = hypot(nextX - x, nextY - y)
            let speed = mode == "G0" ? rapidFeedMMPerMinute : feed
            seconds += distance / max(1, speed) * 60
            x = nextX; y = nextY
        }
        // Hanboost's T1 sends status/network chatter before acknowledging each
        // serial line. Account for the measured per-command turnaround as well
        // as the commanded motion distance.
        return seconds + Double(commandCount) * commandOverhead
    }
}

@MainActor
final class LaserModel: ObservableObject {
    // The T1's serial acknowledgement cadence makes geometric estimates
    // substantially optimistic. Seed this from the user's observed run
    // (13:20 actual / 6:24 predicted); successful jobs refine it over time.
    private static let timingCalibrationKey = "HanBurn.T1TimingCalibration"
    private static let initialTimingCalibration = 800.0 / 384.0
    @Published var portNames: [String] = []
    @Published var selectedPort = ""
    @Published var connectionMode: ConnectionMode = ConnectionMode(rawValue: UserDefaults.standard.string(forKey: "HanBurn.ConnectionMode") ?? "") ?? .usb {
        didSet {
            UserDefaults.standard.set(connectionMode.rawValue, forKey: "HanBurn.ConnectionMode")
            updateJobEstimate()
        }
    }
    @Published var wifiHost = UserDefaults.standard.string(forKey: "HanBurn.WiFiHost") ?? "192.168.4.1" {
        didSet { UserDefaults.standard.set(wifiHost, forKey: "HanBurn.WiFiHost") }
    }
    @Published var wifiPort = UserDefaults.standard.string(forKey: "HanBurn.WiFiPort") ?? "8080" {
        didSet { UserDefaults.standard.set(wifiPort, forKey: "HanBurn.WiFiPort") }
    }
    @Published var connected = false
    @Published var connecting = false
    @Published private(set) var printerConnected = false
    @Published private(set) var firmwareVersion: String?
    @Published private(set) var readingFirmware = false
    @Published var fileName = "No G-code loaded"
    @Published var lines: [String] = []
    @Published var motions: [Motion] = []
    @Published var sent = 0
    @Published var sdProgress = 0.0
    @Published var estimatedJobSeconds = 0.0
    @Published var elapsedJobSeconds = 0.0
    @Published var status = "Choose USB or Wi-Fi and load a G-code file."
    @Published var console = ""
    @Published var consoleDisplayMode: ConsoleDisplayMode = .commands
    @Published var isSending = false
    @Published var showImporter = false
    @Published var showDesignStudio = false
    @Published var showWiFiSetup = false
    @Published var showHomeReconnect = false
    @Published var showSDCard = false
    @Published var showJobHistory = false
    @Published var showDiagnostics = false
    let jobHistory = JobHistoryStore()
    private var activeHistoryID: UUID?
    @Published private(set) var selectedSDFile: T1SDFile?
    private var selectedSDData: Data?
    let designDraft = DesignDraft()
    @Published var jobBlocked = false
    @Published var controllerReady = false
    @Published var jogStepMM = 5.0
    @Published var showHomingPrompt = false

    private var timingCalibration: Double {
        let stored = UserDefaults.standard.double(forKey: Self.timingCalibrationKey)
        return stored > 0 ? min(4, max(0.5, stored)) : Self.initialTimingCalibration
    }

    var savedHomeHost: String {
        UserDefaults.standard.string(forKey: "HanBurn.HomeWiFiHost") ?? (wifiHost == "192.168.4.1" ? "" : wifiHost)
    }

    var savedHomePort: String {
        UserDefaults.standard.string(forKey: "HanBurn.HomeWiFiPort") ?? wifiPort
    }

    func useWiFiAddress(_ address: String, port: String) {
        wifiHost = address
        wifiPort = port
        connectionMode = .wifi
        if address != "192.168.4.1" {
            UserDefaults.standard.set(address, forKey: "HanBurn.HomeWiFiHost")
            UserDefaults.standard.set(port, forKey: "HanBurn.HomeWiFiPort")
        }
    }

    private let serial = SerialConnection()
    private let wifi = WiFiConnection()
    private var connectionID = UUID()
    private var wifiIdle = false
    private var sdFilename: String?
    private var sdStartSent = false
    private var sdObserved = false
    private var sdFinished = false
    private var sdUploadTask: Task<Void, Never>?
    private var nextLine = 0
    private var waitingForAck = false
    private var waitingCommandID: UUID?
    private var waitingForManualAck = false
    private var receiveBuffer = ""
    private var lastPrinterReply: Date?
    private var connectionCheckStartedAt = Date()
    private var waitingForStartupBanner = false
    private var firmwareQueryAttempted = false
    private var firmwareRequestID: UUID?
    private var cancellables = Set<AnyCancellable>()

    init() {
        refreshPorts()
        serial.onText = { [weak self] text in
            // Keep serial chunks in arrival order. Independent Tasks can be
            // scheduled in a different order, which can make a delayed `ok`
            // appear to belong to the wrong command.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.connected, self.connectionMode == .usb else { return }
                self.receive(text)
            }
        }
        serial.onDisconnect = { [weak self] message in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.connectionMode == .usb else { return }
                self.connectionClosed(message)
            }
        }
        wifi.onText = { [weak self] text in self?.receive(text) }
        wifi.onDisconnect = { [weak self] message in self?.connectionClosed(message) }
        wifi.onReady = { [weak self] in self?.wifiConnected() }
    }

    var startDisabledReason: String? {
        if !connected { return "Connect to the controller." }
        if !printerConnected { return "Waiting for a reply from the printer." }
        if lines.isEmpty { return "Load a G-code file." }
        if isSending { return "A job is already running." }
        if jobBlocked { return "Reset or reconnect after the previous stream stopped." }
        if readingFirmware { return "Reading printer firmware." }
        if !controllerReady { return "Waiting for the controller to become ready." }
        return nil
    }

    var estimatedRemainingSeconds: Double {
        let total = lines.count
        guard total > 0 else { return 0 }
        let progress = min(1, max(0, jobProgress))
        let planned = estimatedJobSeconds * (1 - progress)
        guard isSending, progress >= 0.05, progress < 1 else { return planned }
        let measured = elapsedJobSeconds / progress * (1 - progress)
        let measuredWeight = min(0.85, max(0, (progress - 0.05) / 0.45))
        return planned * (1 - measuredWeight) + measured * measuredWeight
    }

    var jobProgress: Double {
        if connectionMode == .wifi { return sdProgress }
        return lines.isEmpty ? 0 : Double(sent) / Double(lines.count)
    }

    private func updateJobEstimate() {
        if connectionMode == .wifi {
            estimatedJobSeconds = GCodeTimeEstimator.estimate(lines, commandOverhead: 0)
        } else {
            estimatedJobSeconds = GCodeTimeEstimator.estimate(lines) * timingCalibration
        }
    }

    func refreshPorts() {
        portNames = SerialConnection.availablePorts()
        if !portNames.contains(selectedPort) { selectedPort = portNames.first ?? "" }
    }

    var canBrowseSDCard: Bool {
        connectionMode == .wifi && printerConnected && wifiIdle && controllerReady &&
            !readingFirmware && !isSending && !waitingForAck && !jobBlocked
    }

    func loadSDCardFile(_ file: T1SDFile, data: Data) {
        guard canBrowseSDCard, let text = String(data: data, encoding: .utf8) else {
            status = "Connect to the idle T1 before loading an SD file."
            return
        }
        let commands = GCodePreview.commandLines(in: text)
        guard !commands.isEmpty else { status = "The SD file contains no G-code."; return }
        useGeneratedGCode(commands, fileName: file.name)
        selectedSDFile = file
        selectedSDData = data
        status = "Loaded SD file \(file.name). Review the preview, then use Start job to run it from the card."
    }

    private func clearSDSelection() {
        selectedSDFile = nil
        selectedSDData = nil
    }

    func load(url: URL) {
        do {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            clearSDSelection()
            lines = GCodePreview.commandLines(in: text)
            fileName = url.lastPathComponent
            motions = GCodePreview.parse(lines)
            updateJobEstimate()
            sent = 0
            sdProgress = 0
            nextLine = 0
            status = "Loaded \(lines.count) command lines. Review the preview before sending."
        } catch { status = "Could not open file: \(error.localizedDescription)" }
    }

    func useGeneratedGCode(_ generated: [String], fileName: String) {
        clearSDSelection()
        lines = generated
        self.fileName = fileName
        motions = GCodePreview.parse(generated)
        updateJobEstimate()
        sent = 0
        sdProgress = 0
        nextLine = 0
        jobBlocked = false
        status = "Generated and loaded \(generated.count) G-code lines. This is not saved to disk yet; use Save G-code… to choose a file location."
    }

    func saveGCode() {
        guard !lines.isEmpty else { status = "Generate or open G-code before saving."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.laserGRBLGCode]
        panel.nameFieldStringValue = fileName.hasSuffix(".nc") ? fileName : fileName + ".nc"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try saveGCode(to: url)
        } catch { status = "Could not save G-code: \(error.localizedDescription)" }
    }

    func saveGCode(to url: URL) throws {
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        clearSDSelection()
        fileName = url.lastPathComponent
        status = "Saved G-code to \(url.path)"
    }

    func toggleConnection() {
        if connected || connecting {
            serial.close()
            wifi.close()
            connectionClosed("Disconnected.")
        } else {
            if connectionMode == .wifi {
                connectWiFi()
                return
            }
            guard !selectedPort.isEmpty else { status = "No serial port selected."; return }
            do {
                // A new serial session is an explicit recovery boundary after
                // a timed-out stream. Do not carry a stale UI lock or cursor
                // from the previous connection into this session.
                isSending = false
                waitingForAck = false
                waitingForManualAck = false
                waitingCommandID = nil
                jobBlocked = false
                controllerReady = false
                waitingForStartupBanner = true
                receiveBuffer = ""
                connectionID = UUID()
                let session = connectionID
                nextLine = 0
                sent = 0
                try serial.open(path: selectedPort)
                connected = true
                beginConnectionCheck()
                controllerReady = false
                let isBluetooth = selectedPort.localizedCaseInsensitiveContains("QR380A")
                status = isBluetooth
                    ? "Bluetooth serial port opened: \(selectedPort). Resetting and waiting for GRBL…"
                    : "Port opened: \(selectedPort). Resetting and waiting for GRBL…"
                // LaserGRBL sends a soft reset on connect. The DTR pulse in
                // open() matches adapters that also reset on a modem-line edge.
                serial.write(String(UnicodeScalar(0x18)!))
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, self.connected, self.connectionID == session else { return }
                    self.serial.write("?")
                    try? await Task.sleep(for: .seconds(5))
                    guard self.connected, self.connectionID == session, !self.printerConnected else { return }
                    self.status = isBluetooth
                        ? "Bluetooth port opened, but no GRBL banner or status reply arrived."
                        : "USB port opened, but no GRBL banner or status reply arrived."
                }
            } catch { status = "Could not connect: \(error.localizedDescription)" }
        }
    }

    private func connectWiFi() {
        let host = wifiHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, let port = UInt16(wifiPort), port > 0 else {
            status = "Enter a valid Wi-Fi address and TCP port (1–65535)."
            return
        }
        connecting = true
        wifiIdle = false
        sdProgress = 0
        controllerReady = false
        jobBlocked = false
        isSending = false
        waitingForAck = false
        waitingForManualAck = false
        waitingCommandID = nil
        waitingForStartupBanner = false
        receiveBuffer = ""
        beginConnectionCheck()
        nextLine = 0
        sent = 0
        connectionID = UUID()
        let session = connectionID
        status = "Connecting to T1 at \(host):\(port)…"
        wifi.open(host: host, port: port)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.connecting, self.connectionID == session else { return }
            self.wifi.close()
            self.connectionClosed("Wi-Fi connection timed out. If the T1 was powered off, use Reconnect to home Wi-Fi.")
        }
    }

    private func wifiConnected() {
        connecting = false
        connected = true
        beginConnectionCheck()
        status = "Wi-Fi connected. Waiting for the T1's GRBL status…"
        let session = connectionID
        // The official app sends a bare '?' every ~2 seconds over TCP.
        wifi.write("?")
        Task { [weak self] in
            while let self, self.connected, self.connectionID == session {
                try? await Task.sleep(for: self.sdStartSent ? .milliseconds(250) : .seconds(2))
                guard self.connected, self.connectionID == session else { return }
                if self.checkWiFiResponse() { return }
                self.wifi.write("?")
            }
        }
    }

    private func beginConnectionCheck() {
        firmwareVersion = nil
        readingFirmware = false
        firmwareQueryAttempted = false
        firmwareRequestID = nil
        printerConnected = false
        lastPrinterReply = nil
        connectionCheckStartedAt = Date()
    }

    private func readFirmwareIfNeeded() {
        guard connected, printerConnected, controllerReady, !firmwareQueryAttempted,
              !isSending, !waitingForAck, !jobBlocked else { return }
        firmwareQueryAttempted = true
        readingFirmware = true
        let requestID = UUID()
        firmwareRequestID = requestID
        appendConsole("> $I")
        write("$I\n") { [weak self] _, error in
            guard let self, self.firmwareRequestID == requestID, let error else { return }
            self.firmwareRequestID = nil
            self.readingFirmware = false
            self.status = "Could not read firmware: \(error)"
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, self.firmwareRequestID == requestID, self.readingFirmware else { return }
            self.firmwareRequestID = nil
            self.readingFirmware = false
            // A missing acknowledgement leaves the command channel ambiguous.
            // Require a fresh session before sending movement or job commands.
            self.jobBlocked = true
            self.status = "Firmware query timed out. Reconnect to the T1 before sending commands."
        }
    }

    private func recordPrinterReply() {
        guard connected else { return }
        lastPrinterReply = Date()
        printerConnected = true
    }

    // A TCP socket can remain open even after the machine has gone offline.
    // Only show Connected while the T1 is replying to its periodic GRBL polls.
    private func checkWiFiResponse() -> Bool {
        let elapsed = Date().timeIntervalSince(lastPrinterReply ?? connectionCheckStartedAt)
        guard elapsed >= 10 else { return false }
        if !isSending && !waitingForAck {
            wifi.close()
            connectionClosed("No reply from the T1. Check its power and Wi-Fi connection, then reconnect.")
            return true
        }
        if printerConnected {
            printerConnected = false
            controllerReady = false
            status = "No recent reply from the T1. The machine may still be running; check it before retrying."
        }
        // An SD upload or engraving may still be running on the machine. Keep
        // polling while the socket is open, so monitoring can recover on reply.
        return false
    }

    private func connectionClosed(_ message: String) {
        finishHistory(.unconfirmed)
        let sdMayBeRunning = sdStartSent
        clearSDSelection()
        clearSDJob()
        if isSending || waitingForAck { jobBlocked = true }
        connectionID = UUID()
        connected = false
        connecting = false
        beginConnectionCheck()
        controllerReady = false
        isSending = false
        waitingForAck = false
        waitingForManualAck = false
        waitingCommandID = nil
        waitingForStartupBanner = false
        wifiIdle = false
        receiveBuffer = ""
        status = sdMayBeRunning ? message + " The SD job may still be running on the T1; check the machine." : message
    }

    private func write(_ text: String, completion: (@MainActor (Int?, String?) -> Void)? = nil) {
        switch connectionMode {
        case .usb: serial.write(text) { count, error in completion?(count, error) }
        case .wifi: wifi.write(text, completion: completion)
        }
    }

    private func beginHistory(name: String, sdFilename: String? = nil, data: Data? = nil) {
        finishHistory(.unconfirmed)
        activeHistoryID = jobHistory.begin(name: name, sdFilename: sdFilename, fileData: data,
                                          connection: connectionMode.rawValue, firmware: firmwareVersion, lines: lines)
    }

    private func finishHistory(_ outcome: JobOutcome) {
        guard let id = activeHistoryID else { return }
        jobHistory.finish(id, outcome: outcome)
        activeHistoryID = nil
    }

    func start() {
        guard !jobBlocked else {
            status = "Job is blocked after a missing acknowledgement. Reset the controller before starting again."
            return
        }
        guard printerConnected, !lines.isEmpty else { status = "Connect to the printer and load a G-code file first."; return }
        guard controllerReady else { status = "Waiting for a fresh GRBL banner or Idle status before starting."; return }
        guard !isSending, !waitingForAck, !readingFirmware else { return }
        if connectionMode == .wifi {
            startSDJob()
            return
        }
        if nextLine >= lines.count { nextLine = 0; sent = 0 }
        elapsedJobSeconds = 0
        isSending = true
        beginHistory(name: fileName)
        status = "Sending G-code. Keep the machine attended."
        Task { @MainActor [weak self] in
            while let self, self.isSending {
                try? await Task.sleep(for: .seconds(1))
                guard self.isSending else { break }
                self.elapsedJobSeconds += 1
            }
        }
        sendNext()
    }

    private func startSDJob() {
        guard wifiIdle else { status = "Wait for the T1 to become idle before uploading a job."; return }
        let jobName = fileName
        let existingFile = selectedSDFile
        let previewData = selectedSDData
        let filename = existingFile?.name ?? "hanburn_" + UUID().uuidString.prefix(8).uppercased() + ".nc"
        let data = Data((lines.joined(separator: "\n") + "\n").utf8)
        let host = wifiHost.trimmingCharacters(in: .whitespacesAndNewlines)
        clearSDJob()
        sdFilename = filename
        sdProgress = 0
        sent = 0
        elapsedJobSeconds = 0
        isSending = true
        status = existingFile != nil ? "Checking the selected SD card file…" : "Uploading G-code to the T1's SD card…"
        if existingFile == nil { appendConsole("Uploading \(filename) (\(data.count) bytes)") }
        sdUploadTask = Task { [weak self] in
            do {
                if let existingFile {
                    let currentData = try await T1SDCard.download(host: host, file: existingFile)
                    guard currentData == previewData else { throw T1SDCardError.changed }
                } else {
                    try await T1SDUpload.upload(host: host, filename: filename, gcode: data)
                }
                guard let self, !Task.isCancelled, self.connected, self.sdFilename == filename else { return }
                guard self.wifiIdle else {
                    self.stopSDJob("The T1 is no longer idle. Uploaded file was not started.")
                    return
                }
                self.beginHistory(name: jobName, sdFilename: filename, data: previewData ?? data)
                self.sdStartSent = true
                self.controllerReady = false
                self.status = "SD file ready. Waiting for the T1 to start engraving…"
                let command = "[ESP220]/" + filename
                self.appendConsole("> " + command)
                self.wifi.write(command + "\n") { [weak self] _, error in
                    guard let self, let error, self.sdFilename == filename else { return }
                    self.stopSDJob("Could not confirm SD job start: \(error)")
                }
                self.wifi.write("?")
                let started = Date()
                while self.sdFilename == filename {
                    try await Task.sleep(for: .seconds(1))
                    guard self.sdFilename == filename else { return }
                    self.elapsedJobSeconds = Date().timeIntervalSince(started)
                    if self.elapsedJobSeconds > 10 && !self.sdObserved && !self.sdFinished {
                        self.stopSDJob("The T1 did not confirm job start. Check the machine before retrying.")
                    }
                }
            } catch {
                guard let self, !Task.isCancelled, self.sdFilename == filename else { return }
                self.stopSDJob("Could not prepare SD job: \(error.localizedDescription)")
            }
        }
    }

    private func clearSDJob() {
        sdUploadTask?.cancel()
        sdUploadTask = nil
        sdFilename = nil
        sdStartSent = false
        sdObserved = false
        sdFinished = false
    }

    private func stopSDJob(_ message: String) {
        finishHistory(.unconfirmed)
        let mayBeRunning = sdStartSent
        clearSDJob()
        isSending = false
        jobBlocked = mayBeRunning
        controllerReady = wifiIdle && !mayBeRunning
        status = message
    }

    private func receiveSDStatus(_ row: String) {
        let report = row.lowercased()
        wifiIdle = (report.hasPrefix("<idle|") || report.hasPrefix("<idle>")) && !report.contains("|sd:")
        guard sdStartSent, let filename = sdFilename else { return }
        if let field = row.split(separator: "|").first(where: { $0.hasPrefix("SD:") }) {
            let values = field.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: ">")).split(separator: ",", maxSplits: 1)
            guard values.count == 2, values[1] == "/" + filename,
                  let percent = Double(values[0]), percent.isFinite else {
                stopSDJob("The T1 reports a different SD job. Check the machine before retrying.")
                return
            }
            sdObserved = true
            sdProgress = max(sdProgress, min(1, max(0, percent / 100)))
            sent = min(lines.count, Int(sdProgress * Double(lines.count)))
            if !sdFinished { status = "Engraving from SD card — \(Int(sdProgress * 100))% complete." }
        } else if sdFinished && wifiIdle {
            finishHistory(.completed)
            sdProgress = 1
            sent = lines.count
            clearSDJob()
            isSending = false
            controllerReady = true
            status = "SD job complete. The T1 is idle."
        } else if sdObserved && wifiIdle {
            stopSDJob("The SD job ended without a completion message. Check the result before retrying.")
        }
    }

    func hold() {
        guard connected else { return }
        guard !(connectionMode == .wifi && isSending && !sdStartSent) else { return }
        write("!")
        status = "Feed hold sent. Use Resume to continue."
    }

    func resume() {
        guard connected else { return }
        guard !(connectionMode == .wifi && isSending && !sdStartSent) else { return }
        write("~")
        status = "Resume sent."
    }

    func home() {
        sendManualCommand("$H", status: "Homing the machine…")
    }

    func jog(x: Double, y: Double, step: Double) {
        let command = String(format: "$J=G91 G21 X%.3f Y%.3f F500", x * step, y * step)
        sendManualCommand(command, status: "Jogging the head…")
    }

    private func sendManualCommand(_ command: String, status message: String) {
        guard printerConnected, controllerReady, !isSending, !waitingForAck, !readingFirmware, !jobBlocked else {
            status = "Head controls are unavailable while a job is active or the controller needs reset."
            return
        }
        let commandID = UUID()
        waitingForAck = true
        waitingForManualAck = true
        waitingCommandID = commandID
        status = message
        appendConsole("> " + command)
        write(command + "\n") { [weak self] count, error in
            Task { @MainActor in
                guard let self, self.waitingCommandID == commandID else { return }
                if let error {
                    self.waitingForAck = false
                    self.waitingForManualAck = false
                    self.waitingCommandID = nil
                    self.status = "Write failed for \(command): \(error)"
                    self.appendConsole("! TX failed: \(error)")
                } else if let count {
                    self.appendConsole("TX accepted \(count) bytes")
                }
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, self.waitingForManualAck,
                  self.waitingCommandID == commandID else { return }
            self.waitingForAck = false
            self.waitingForManualAck = false
            self.waitingCommandID = nil
            self.status = "No GRBL acknowledgement received for: \(command)."
        }
    }

    func reset() {
        guard connected else { return }
        finishHistory(.stopped)
        if connectionMode == .wifi { clearSDJob(); sdProgress = 0; wifiIdle = false }
        write(String(UnicodeScalar(0x18)!))
        isSending = false; waitingForAck = false
        waitingForManualAck = false
        waitingCommandID = nil
        jobBlocked = false
        controllerReady = false
        beginConnectionCheck()
        waitingForStartupBanner = true
        nextLine = 0
        sent = 0
        status = "Soft reset sent; controller will reinitialize."
    }

    func clearConsole() {
        console = ""
    }

    private func sendNext() {
        guard isSending, connected, !waitingForAck else { return }
        while nextLine < lines.count {
            let line = lines[nextLine]
            nextLine += 1
            let code: Substring
            if let commentStart = line.firstIndex(of: ";") { code = line[..<commentStart] }
            else { code = Substring(line) }
            let command = code.trimmingCharacters(in: .whitespaces)
            if command.isEmpty { continue }
            waitingForAck = true
            let commandID = UUID()
            waitingCommandID = commandID
            appendConsole("> " + command)
            // The Windows LaserGRBL sender terminates each command with LF.
            write(command + "\n") { [weak self] count, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let error {
                        guard self.waitingCommandID == commandID else { return }
                        self.waitingForAck = false
                        self.waitingCommandID = nil
                        self.finishHistory(.failed)
                        self.isSending = false
                        self.jobBlocked = true
                        self.status = "Write failed for \(command): \(error)"
                        self.appendConsole("! TX failed: \(error)")
                    } else if let count {
                        self.appendConsole("TX accepted \(count) bytes")
                    }
                }
            }
            Task { [weak self] in
                // Hanboost's GRBL firmware may acknowledge a motion line only
                // after execution; a 20 mm move at F300 takes four seconds.
                try? await Task.sleep(for: .seconds(30))
                guard let self, self.isSending, self.waitingForAck,
                      self.waitingCommandID == commandID else { return }
                self.waitingForAck = false
                self.waitingCommandID = nil
                self.finishHistory(.unconfirmed)
                self.isSending = false
                self.jobBlocked = true
                self.status = "No GRBL acknowledgement received for: \(command). Job stream stopped."
            }
            return
        }
        finishHistory(.streamed)
        isSending = false
        let observedRatio = elapsedJobSeconds / max(1, estimatedJobSeconds)
        let updatedCalibration = min(4, max(0.5, timingCalibration * (0.7 + 0.3 * observedRatio)))
        UserDefaults.standard.set(updatedCalibration, forKey: Self.timingCalibrationKey)
        status = "Job stream complete. Controller acknowledged \(sent) lines."
    }

    private func receive(_ text: String) {
        guard connected else { return }
        receiveBuffer += text
        var sawIdleReport = false
        while let end = receiveBuffer.firstIndex(where: \.isNewline) {
            let rawRow = String(receiveBuffer[..<end])
            let row = String(rawRow.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let delimiter = receiveBuffer[end]
            var next = receiveBuffer.index(after: end)
            if delimiter == "\r", next < receiveBuffer.endIndex, receiveBuffer[next] == "\n" {
                next = receiveBuffer.index(after: next)
            }
            receiveBuffer = String(receiveBuffer[next...])
            guard !row.isEmpty else { continue }
            appendConsole(row)
            let lower = row.lowercased()
            let isStatusReport = row.hasPrefix("<") && row.contains(">")
            let isBanner = lower.range(of: #"grbl\s+1\.1"#, options: .regularExpression) != nil
            let isAcknowledgement = lower.range(of: #"(?<![a-z])ok$"#, options: .regularExpression) != nil
            let isControllerError = lower.hasPrefix("error:") || lower.hasPrefix("alarm:")
            if isStatusReport {
                sawIdleReport = lower.hasPrefix("<idle") && !lower.contains("|sd:")
            }
            if isStatusReport || isBanner || isAcknowledgement || isControllerError || lower.contains("sd print finish!") {
                recordPrinterReply()
            }
            if readingFirmware {
                if let version = T1ControllerInfo.firmwareVersion(in: row),
                   firmwareVersion == nil || version.hasPrefix("V") {
                    firmwareVersion = version
                }
                if isAcknowledgement {
                    if firmwareVersion != nil { readingFirmware = false; firmwareRequestID = nil }
                    continue
                }
                if lower.hasPrefix("error:") {
                    readingFirmware = false
                    firmwareRequestID = nil
                    continue
                }
            }
            if connectionMode == .wifi {
                if lower.contains("sd print finish!"), sdStartSent {
                    sdFinished = true
                    sdProgress = 1
                    sent = lines.count
                    status = "SD file finished. Waiting for the T1 to become idle…"
                    continue
                }
                if row.hasPrefix("<") {
                    let trackingSD = sdStartSent
                    receiveSDStatus(row)
                    if trackingSD || isSending { continue }
                }
            }
            let controllerBootMessage = isBanner
                || lower.contains("[msg:local access point")
                || lower.contains("[msg:http started")
                || lower.contains("[msg:telnet started")
            if controllerBootMessage, isSending, !waitingForStartupBanner {
                // Hanboost prints these messages during boot. A boot in the
                // middle of a job means the current command may have been
                // lost; do not treat the boot sequence's trailing `ok` as its
                // acknowledgement or continue sending into a reinitialized
                // controller.
                finishHistory(.unconfirmed)
                isSending = false
                clearSDJob()
                waitingForAck = false
                waitingCommandID = nil
                jobBlocked = true
                controllerReady = false
                status = "The controller restarted during the job. Stream stopped; reset or reconnect before retrying."
                continue
            }
            // Some T1 startup firmware messages arrive as one combined row
            // with no CR/LF between [MSG:...], the GRBL banner, and `ok`.
            // Look for the banner within the row instead of requiring it to
            // be the first characters.
            if controllerBootMessage && isBanner {
                controllerReady = true
                if waitingForStartupBanner {
                    jobBlocked = false
                    isSending = false
                    waitingForAck = false
                    waitingForManualAck = false
                    waitingCommandID = nil
                    nextLine = 0
                    sent = 0
                    waitingForStartupBanner = false
                }
            } else if row.hasPrefix("<") {
                if connectionMode == .wifi {
                    if !isSending && !waitingForAck {
                        controllerReady = wifiIdle
                        if controllerReady { waitingForStartupBanner = false }
                    }
                } else {
                    controllerReady = true
                }
            }
            // Hanboost sometimes concatenates GRBL replies directly onto a
            // status record, e.g. `...WCO:0,0,0>ok` with no whitespace or CRLF.
            // Match `ok` as a token at the end of a complete row regardless
            // of which punctuation precedes it.
            if isAcknowledgement {
                controllerReady = true
                acknowledgeCurrentCommand()
            } else if isControllerError {
                finishHistory(.failed)
                clearSDJob()
                waitingForAck = false; waitingCommandID = nil; isSending = false; jobBlocked = true
                waitingForManualAck = false
                status = "Controller reported \(row). Job stream stopped."
            } else if lower.hasPrefix("<") {
                status = "Controller: \(row)"
            }
        }

        // Some T1 responses arrive without CR/LF. First consume complete
        // lines above, then look for one standalone acknowledgement in the
        // remaining tail so the same `ok` cannot advance two commands.
        let ackPattern = #"(?i)(?<![a-z])ok(?![a-z])"#
        if connectionMode == .usb, let range = receiveBuffer.range(of: ackPattern, options: .regularExpression) {
            let prefix = String(receiveBuffer[..<range.lowerBound])
            if !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { appendConsole(prefix) }
            let match = String(receiveBuffer[range])
            if match.lowercased().contains("ok") { appendConsole("ok") }
            receiveBuffer.removeSubrange(range)
            recordPrinterReply()
            controllerReady = true
            if readingFirmware {
                if firmwareVersion != nil { readingFirmware = false; firmwareRequestID = nil }
            } else {
                acknowledgeCurrentCommand()
            }
        }
        if sawIdleReport { readFirmwareIfNeeded() }
    }

    private func acknowledgeCurrentCommand() {
        guard waitingForAck else { return }
        if waitingForManualAck {
            waitingForAck = false
            waitingForManualAck = false
            waitingCommandID = nil
            status = "Controller acknowledged the head command."
            return
        }
        sent += 1
        waitingForAck = false
        waitingCommandID = nil
        sendNext()
    }

    private func appendConsole(_ row: String) {
        let compactRows = row.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !compactRows.isEmpty else { return }
        console = String((console + compactRows.joined(separator: "\n") + "\n").suffix(6000))
    }
}

enum GCodePreview {
    static func commandLines(in text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix(";") && !$0.hasPrefix("(") }
    }

    static func parse(_ lines: [String]) -> [Motion] {
        var x = 0.0, y = 0.0
        var result: [Motion] = [Motion(id: 0, x: 0, y: 0, rapid: true)]
        for line in lines {
            let clean = line.split(separator: ";", maxSplits: 1).first.map(String.init)?.uppercased() ?? ""
            guard clean.contains("G0") || clean.contains("G1") else { continue }
            let rapid = clean.range(of: #"\bG0\b"#, options: .regularExpression) != nil
                || clean.range(of: #"\bS0(?:\s|$)"#, options: .regularExpression) != nil
            if let range = clean.range(of: #"\bX\s*(-?\d+(?:\.\d+)?)"#, options: .regularExpression),
               let number = Double(clean[range].dropFirst().trimmingCharacters(in: .whitespaces)) { x = number }
            if let range = clean.range(of: #"\bY\s*(-?\d+(?:\.\d+)?)"#, options: .regularExpression),
               let number = Double(clean[range].dropFirst().trimmingCharacters(in: .whitespaces)) { y = number }
            result.append(Motion(id: result.count, x: x, y: y, rapid: rapid))
        }
        return result
    }
}
