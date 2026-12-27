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

enum GCodeTimeEstimator {
    static func estimate(_ lines: [String], rapidFeedMMPerMinute: Double = 3000) -> Double {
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
        return seconds + Double(commandCount) * 0.42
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
    @Published var connected = false
    @Published var fileName = "No G-code loaded"
    @Published var lines: [String] = []
    @Published var motions: [Motion] = []
    @Published var sent = 0
    @Published var estimatedJobSeconds = 0.0
    @Published var elapsedJobSeconds = 0.0
    @Published var status = "Choose a serial port and load a G-code file."
    @Published var console = ""
    @Published var consoleDisplayMode: ConsoleDisplayMode = .commands
    @Published var isSending = false
    @Published var showImporter = false
    @Published var showDesignStudio = false
    let designDraft = DesignDraft()
    @Published var jobBlocked = false
    @Published var controllerReady = false
    @Published var jogStepMM = 5.0

    private var timingCalibration: Double {
        let stored = UserDefaults.standard.double(forKey: Self.timingCalibrationKey)
        return stored > 0 ? min(4, max(0.5, stored)) : Self.initialTimingCalibration
    }

    private let serial = SerialConnection()
    private var nextLine = 0
    private var waitingForAck = false
    private var waitingCommandID: UUID?
    private var waitingForManualAck = false
    private var receiveBuffer = ""
    private var receivedControllerResponse = false
    private var waitingForStartupBanner = false
    private var cancellables = Set<AnyCancellable>()

    init() {
        refreshPorts()
        serial.onText = { [weak self] text in
            // Keep serial chunks in arrival order. Independent Tasks can be
            // scheduled in a different order, which can make a delayed `ok`
            // appear to belong to the wrong command.
            DispatchQueue.main.async { [weak self] in self?.receive(text) }
        }
        serial.onDisconnect = { [weak self] message in
            DispatchQueue.main.async { [weak self] in
                self?.connected = false
                self?.isSending = false
                self?.waitingForAck = false
                self?.waitingForManualAck = false
                self?.waitingCommandID = nil
                self?.status = message
            }
        }
    }

    var startDisabledReason: String? {
        if !connected { return "Connect to the controller." }
        if lines.isEmpty { return "Load a G-code file." }
        if isSending { return "A job is already running." }
        if jobBlocked { return "Reset or reconnect after the previous stream stopped." }
        if !controllerReady { return "Waiting for a GRBL response." }
        return nil
    }

    var estimatedRemainingSeconds: Double {
        let total = lines.count
        guard total > 0 else { return 0 }
        let progress = min(1, max(0, Double(sent) / Double(total)))
        let planned = estimatedJobSeconds * (1 - progress)
        guard isSending, sent >= 10, sent < total else { return planned }
        let measured = elapsedJobSeconds / Double(sent) * Double(total - sent)
        let measuredWeight = min(0.85, max(0, (progress - 0.05) / 0.45))
        return planned * (1 - measuredWeight) + measured * measuredWeight
    }

    func refreshPorts() {
        portNames = SerialConnection.availablePorts()
        if !portNames.contains(selectedPort) { selectedPort = portNames.first ?? "" }
    }

    func load(url: URL) {
        do {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let text = try String(contentsOf: url, encoding: .utf8)
            lines = text.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && !$0.hasPrefix(";") && !$0.hasPrefix("(") }
            fileName = url.lastPathComponent
            motions = GCodePreview.parse(lines)
        estimatedJobSeconds = GCodeTimeEstimator.estimate(lines) * timingCalibration
            sent = 0
            nextLine = 0
            status = "Loaded \(lines.count) command lines. Review the preview before sending."
        } catch { status = "Could not open file: \(error.localizedDescription)" }
    }

    func useGeneratedGCode(_ generated: [String], fileName: String) {
        lines = generated
        self.fileName = fileName
        motions = GCodePreview.parse(generated)
        estimatedJobSeconds = GCodeTimeEstimator.estimate(generated) * timingCalibration
        sent = 0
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
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            status = "Saved G-code to \(url.path)"
        } catch { status = "Could not save G-code: \(error.localizedDescription)" }
    }

    func toggleConnection() {
        if connected {
            serial.close(); connected = false; isSending = false
            waitingForAck = false; waitingForManualAck = false; waitingCommandID = nil
            status = "Disconnected."
        } else {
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
                nextLine = 0
                sent = 0
                try serial.open(path: selectedPort)
                connected = true
                receivedControllerResponse = false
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
                    guard let self, self.connected else { return }
                    self.serial.write("?")
                    try? await Task.sleep(for: .seconds(5))
                    guard self.connected, !self.controllerReady else { return }
                    self.status = isBluetooth
                        ? "Bluetooth port opened, but no GRBL banner or status reply arrived."
                        : "USB port opened, but no GRBL banner or status reply arrived."
                }
            } catch { status = "Could not connect: \(error.localizedDescription)" }
        }
    }

    func start() {
        guard !jobBlocked else {
            status = "Job is blocked after a missing acknowledgement. Reset the controller before starting again."
            return
        }
        guard connected, !lines.isEmpty else { status = "Connect and load a G-code file first."; return }
        guard controllerReady else { status = "Waiting for a fresh GRBL banner or Idle status before starting."; return }
        if nextLine >= lines.count { nextLine = 0; sent = 0 }
        elapsedJobSeconds = 0
        isSending = true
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

    func hold() {
        guard connected else { return }
        serial.write("!")
        status = "Feed hold sent. Use Resume to continue."
    }

    func resume() {
        guard connected else { return }
        serial.write("~")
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
        guard connected, controllerReady, !isSending, !waitingForAck, !jobBlocked else {
            status = "Head controls are unavailable while a job is active or the controller needs reset."
            return
        }
        let commandID = UUID()
        waitingForAck = true
        waitingForManualAck = true
        waitingCommandID = commandID
        status = message
        appendConsole("> " + command)
        serial.write(command + "\n") { [weak self] count, error in
            Task { @MainActor in
                guard let self, self.waitingCommandID == commandID else { return }
                if let error {
                    self.waitingForAck = false
                    self.waitingForManualAck = false
                    self.waitingCommandID = nil
                    self.status = "Serial write failed for \(command): \(error)"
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
        serial.write(String(UnicodeScalar(0x18)!))
        isSending = false; waitingForAck = false
        waitingForManualAck = false
        waitingCommandID = nil
        jobBlocked = false
        controllerReady = false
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
            serial.write(command + "\n") { [weak self] count, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let error {
                        guard self.waitingCommandID == commandID else { return }
                        self.waitingForAck = false
                        self.waitingCommandID = nil
                        self.isSending = false
                        self.jobBlocked = true
                        self.status = "Serial write failed for \(command): \(error)"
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
                self.isSending = false
                self.jobBlocked = true
                self.status = "No GRBL acknowledgement received for: \(command). Job stream stopped."
            }
            return
        }
        isSending = false
        let observedRatio = elapsedJobSeconds / max(1, estimatedJobSeconds)
        let updatedCalibration = min(4, max(0.5, timingCalibration * (0.7 + 0.3 * observedRatio)))
        UserDefaults.standard.set(updatedCalibration, forKey: Self.timingCalibrationKey)
        status = "Job stream complete. Controller acknowledged \(sent) lines."
    }

    private func receive(_ text: String) {
        if !text.isEmpty { receivedControllerResponse = true }
        receiveBuffer += text
        while let end = receiveBuffer.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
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
            let controllerBootMessage = lower.range(of: #"grbl\s+1\.1"#, options: .regularExpression) != nil
                || lower.contains("[msg:local access point")
                || lower.contains("[msg:http started")
                || lower.contains("[msg:telnet started")
            if controllerBootMessage, isSending, !waitingForStartupBanner {
                // Hanboost prints these messages during boot. A boot in the
                // middle of a job means the current command may have been
                // lost; do not treat the boot sequence's trailing `ok` as its
                // acknowledgement or continue sending into a reinitialized
                // controller.
                isSending = false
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
            if controllerBootMessage && lower.range(of: #"grbl\s+1\.1"#, options: .regularExpression) != nil {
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
                controllerReady = true
            }
            // Hanboost sometimes concatenates GRBL replies directly onto a
            // status record, e.g. `...WCO:0,0,0>ok` with no whitespace or CRLF.
            // Match `ok` as a token at the end of a complete row regardless
            // of which punctuation precedes it.
            let isAcknowledgement = lower.range(of: #"(?<![a-z])ok$"#, options: .regularExpression) != nil
            if isAcknowledgement {
                controllerReady = true
                acknowledgeCurrentCommand()
            } else if lower.hasPrefix("error:") || lower.hasPrefix("alarm:") {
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
        if let range = receiveBuffer.range(of: ackPattern, options: .regularExpression) {
            let prefix = String(receiveBuffer[..<range.lowerBound])
            if !prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { appendConsole(prefix) }
            let match = String(receiveBuffer[range])
            if match.lowercased().contains("ok") { appendConsole("ok") }
            receiveBuffer.removeSubrange(range)
            controllerReady = true
            acknowledgeCurrentCommand()
        }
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
