import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum HanBurnDiagnostics {
    static func controllerStats(host: String) async throws -> [String] {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        components.path = "/command"
        components.queryItems = [URLQueryItem(name: "commandText", value: "[ESP420]")]
        guard let url = components.url else { throw T1SDCardError.invalidURL }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6))
        guard (response as? HTTPURLResponse)?.statusCode == 200, let text = String(data: data, encoding: .utf8) else {
            throw T1SDCardError.invalidListing
        }
        // ESP420 also includes the connected SSID, IP, hostname and device ID.
        // Copy only the nonsensitive technical fields into the exported report.
        let permitted: Set<String> = ["CPU Frequency", "CPU Temperature", "Free memory", "SDK", "Board Version", "Firmware", "Flash Size",
                                      "Baud rate", "Sleep mode", "Available Size for update", "Available Size for SPIFFS", "Web port", "Data port",
                                      "Current WiFi Mode", "Signal", "Phy Mode", "Channel", "IP Mode", "Disabled Mode", "FW version"]
        return text.components(separatedBy: .newlines).compactMap { row in
            guard let index = row.firstIndex(of: ":") else { return nil }
            let label = row[..<index].trimmingCharacters(in: .whitespaces)
            guard permitted.contains(label) else { return nil }
            return String(row.prefix(180))
        }
    }

    static func report(model: LaserModel, controllerStats: [String] = [], statsMessage: String) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development"
        let status = statusSummary(model.status)
        var rows = [
            "HanBurn diagnostics", "Generated: \(Date().formatted(date: .numeric, time: .standard))",
            "App version: \(version)", "macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Architecture: \(architecture)", "", "Connection", "Mode: \(model.connectionMode.rawValue)",
            "Transport open: \(model.connected)", "Printer responding: \(model.printerConnected)",
            "Connecting: \(model.connecting)", "Controller ready: \(model.controllerReady)",
            "Firmware: \(model.firmwareVersion ?? "Unavailable")", "TCP port: \(UInt16(model.wifiPort).map(String.init) ?? "Unavailable")",
            "Job blocked: \(model.jobBlocked)", "Status: \(status)", "", "Job state",
            "Active job: \(model.isSending)", "G-code lines: \(model.lines.count)",
            "Elapsed: \(jobDurationText(model.elapsedJobSeconds))", "Progress: \(Int(min(1, max(0, model.jobProgress)) * 100))%",
            "Recorded finished jobs: \(model.jobHistory.finishedCount)", "Recorded finished job time: \(jobDurationText(model.jobHistory.finishedTime))",
            "", "Controller diagnostics", statsMessage
        ]
        rows += controllerStats
        rows += ["", "Recent controller protocol events (redacted)"]
        let events = safeConsoleEvents(model.console)
        rows += events.isEmpty ? ["No matching protocol events recorded."] : events
        rows += ["", "Recent recorded job outcomes (filenames omitted)"]
        if model.jobHistory.records.isEmpty { rows.append("No jobs recorded.") }
        for record in model.jobHistory.records.prefix(10) {
            rows.append("\(record.startedAt.formatted(date: .numeric, time: .shortened)) | \(record.connection) | \(record.outcome.rawValue) | \(record.duration.map(jobDurationText) ?? "Unknown duration") | \(record.lineCount) lines")
        }
        rows += ["", "Network names, credentials, addresses, filenames, file contents and full G-code commands are excluded."]
        return rows.joined(separator: "\n") + "\n"
    }

    private static var architecture: String {
        #if arch(arm64)
        return "Apple Silicon (arm64)"
        #else
        return "Intel (x86_64)"
        #endif
    }

    static func safeConsoleEvents(_ console: String) -> [String] {
        let safeStatus = #"^<(Idle|Run|Hold|Alarm|Door|Home|Check|Sleep|Jog)(?=[:|>])"#
        let codes = #"(?i)^(?:error|alarm):\s*\d+"#
        var events: [String] = []
        for raw in console.split(whereSeparator: \.isNewline) {
            let row = String(raw).trimmingCharacters(in: .whitespaces)
            let lower = row.lowercased()
            var event: String?
            if let range = row.range(of: codes, options: .regularExpression) {
                event = String(row[range])
            } else if let range = row.range(of: safeStatus, options: [.regularExpression, .caseInsensitive]) {
                event = "Controller state: " + row[range].dropFirst()
                if let match = row.range(of: #"\|SD:\d+(?:\.\d+)?"#, options: .regularExpression) {
                    event! += " " + row[match].dropFirst()
                }
            } else if lower == "ok" { event = "Controller acknowledgement (ok)" }
            else if lower.hasPrefix("[msg:mode=sta:") { event = "Controller reported station mode" }
            else if lower.hasPrefix("[msg:mode=ap:") { event = "Controller reported hotspot mode" }
            else if lower.contains("sd print finish!") { event = "SD print completion reported" }
            else if lower.hasPrefix("> [esp220]") { event = "Start SD file command" }
            else if row == "> $I" { event = "Firmware identification query" }
            else if row == "> $H" { event = "Homing command" }
            else if lower.hasPrefix("> $j=") { event = "Jog command" }
            else if lower.hasPrefix("! tx failed:") { event = "Controller write failed" }
            else if lower.hasPrefix("uploading ") { event = "G-code upload started" }
            else if lower.contains("grbl 1.1") { event = "GRBL startup banner received" }
            else if lower.contains("[msg:telnet started") { event = "GRBL TCP service started" }
            else if lower.contains("[msg:http started") { event = "HTTP service started" }
            else if lower.contains("tilt sensor") { event = "Tilt sensor event" }
            else if lower.contains("flame err") { event = "Flame sensor event" }
            if let event, events.last != event { events.append(event) }
        }
        return Array(events.suffix(70))
    }

    private static func statusSummary(_ status: String) -> String {
        if let code = status.range(of: #"(?i)(?:error|alarm):\s*\d+"#, options: .regularExpression) { return String(status[code]) }
        if let state = safeConsoleEvents(status.replacingOccurrences(of: "Controller: ", with: "")).last { return state }
        let known = ["Choose USB or Wi-Fi", "No reply from the T1", "No recent reply from the T1", "Wi-Fi connection timed out",
                     "Wi-Fi connection failed", "Wi-Fi connection lost", "Could not connect", "Firmware query timed out", "Could not read firmware",
                     "Could not prepare SD job", "The T1 did not confirm job start", "The T1 reports a different SD job", "The SD job ended without a completion message",
                     "SD job complete", "Job stream complete", "No GRBL acknowledgement received", "The controller restarted during the job",
                     "Write failed", "Feed hold sent", "Resume sent", "Disconnected", "Sending G-code", "Uploading G-code", "Engraving from SD card"]
        return known.first(where: { status.hasPrefix($0) }) ?? "See connection and job state above."
    }
}

@MainActor
private final class DiagnosticsState: ObservableObject {
    @Published var report = ""
    @Published var busy = false
    @Published var message = ""
}

struct DiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: LaserModel
    @StateObject private var state = DiagnosticsState()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Diagnostics report", systemImage: "stethoscope").font(.title2.bold())
            Text("Review the report before sharing it with HanBurn support. It excludes credentials and design contents.")
                .foregroundStyle(.secondary)
            ScrollView {
                Text(state.report).font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(10)
            }.frame(height: 360).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                if state.busy { ProgressView().controlSize(.small) }
                Text(state.message).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                Button("Refresh report") { Task { await refresh() } }.disabled(state.busy)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save report…") { save() }.buttonStyle(.borderedProminent).disabled(state.report.isEmpty || state.busy)
            }
        }.padding(24).frame(width: 680)
            .task { await refresh() }
    }

    private func refresh() async {
        guard !state.busy else { return }
        state.busy = true
        defer { state.busy = false }
        let availability = "Live controller stats are available when connected to an idle T1 over Wi-Fi."
        state.report = HanBurnDiagnostics.report(model: model, statsMessage: availability)
        state.message = "Preparing report…"
        if model.canBrowseSDCard {
            do {
                let stats = try await HanBurnDiagnostics.controllerStats(host: model.wifiHost)
                guard !Task.isCancelled else { return }
                state.report = HanBurnDiagnostics.report(model: model, controllerStats: stats,
                    statsMessage: stats.isEmpty ? "No recognized diagnostic fields returned." : "Read-only ESP420 response:")
            } catch {
                state.report = HanBurnDiagnostics.report(model: model, statsMessage: "Live diagnostic query did not return a usable response.")
            }
        }
        state.message = "Report ready to save."
    }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "HanBurn-diagnostics-\(stamp).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try state.report.write(to: url, atomically: true, encoding: .utf8)
            state.message = "Saved \(url.lastPathComponent)."
        } catch { state.message = "Could not save the report: \(error.localizedDescription)" }
    }
}
