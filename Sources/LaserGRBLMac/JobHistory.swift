import SwiftUI
import CryptoKit

enum JobOutcome: String, Codable {
    case running = "Running"
    case completed = "Completed"
    case streamed = "USB commands acknowledged"
    case stopped = "Stop requested"
    case failed = "Failed"
    case unconfirmed = "Unconfirmed"

    var finished: Bool { self == .completed || self == .streamed }
}

struct JobRecord: Codable, Identifiable {
    let id: UUID
    let name: String
    let sdFilename: String?
    let fileDigest: String?
    let startedAt: Date
    var endedAt: Date?
    var outcome: JobOutcome
    let connection: String
    let firmware: String?
    let lineCount: Int
    let peakPower: Double?
    let maxFeed: Double?

    var duration: TimeInterval? { endedAt.map { max(0, $0.timeIntervalSince(startedAt)) } }
}

@MainActor
final class JobHistoryStore: ObservableObject {
    @Published private(set) var records: [JobRecord]
    private let defaults: UserDefaults
    private static let key = "HanBurn.JobHistory.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        records = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([JobRecord].self, from: $0) } ?? []
        // A new app session cannot confirm the outcome of a job left running in the previous one.
        if records.contains(where: { $0.outcome == .running }) {
            for index in records.indices where records[index].outcome == .running {
                records[index].outcome = .unconfirmed
            }
            persist()
        }
    }

    static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func programmedSettings(_ lines: [String]) -> (power: Double?, feed: Double?) {
        var peakPower: Double?, maxFeed: Double?
        let pattern = try! NSRegularExpression(pattern: #"(?i)([SF])\s*([0-9]+(?:\.[0-9]+)?)"#)
        for line in lines {
            let code = String(line.prefix(while: { $0 != ";" })).replacingOccurrences(of: #"\([^)]*\)"#, with: "", options: .regularExpression)
            let ns = code as NSString
            for match in pattern.matches(in: code, range: NSRange(location: 0, length: ns.length)) {
                guard let number = Double(ns.substring(with: match.range(at: 2))), number.isFinite else { continue }
                if ns.substring(with: match.range(at: 1)).uppercased() == "S" {
                    peakPower = max(peakPower ?? 0, number)
                } else {
                    maxFeed = max(maxFeed ?? 0, number)
                }
            }
        }
        return (peakPower, maxFeed)
    }

    @discardableResult
    func begin(name: String, sdFilename: String?, fileData: Data?, connection: String,
               firmware: String?, lines: [String], at: Date = Date()) -> UUID {
        let settings = Self.programmedSettings(lines)
        let entry = JobRecord(id: UUID(), name: name, sdFilename: sdFilename,
                              fileDigest: fileData.map(Self.digest), startedAt: at, endedAt: nil,
                              outcome: .running, connection: connection, firmware: firmware,
                              lineCount: lines.count, peakPower: settings.power, maxFeed: settings.feed)
        records.insert(entry, at: 0)
        persist()
        return entry.id
    }

    func finish(_ id: UUID, outcome: JobOutcome, at: Date = Date()) {
        guard outcome != .running, let index = records.firstIndex(where: { $0.id == id && $0.outcome == .running }) else { return }
        records[index].outcome = outcome
        records[index].endedAt = at
        persist()
    }

    var finishedCount: Int { records.filter { $0.outcome.finished }.count }
    var finishedTime: TimeInterval { records.filter { $0.outcome.finished }.compactMap(\.duration).reduce(0, +) }

    func lastPrintDate(filename: String, data: Data) -> Date? {
        let digest = Self.digest(data)
        return records.filter { $0.outcome == .completed && $0.sdFilename == filename && $0.fileDigest == digest }
            .compactMap(\.endedAt).max()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.key) }
    }
}

func jobDurationText(_ duration: TimeInterval) -> String {
    let seconds = max(0, Int(duration.rounded()))
    return String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
}

struct JobHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var history: JobHistoryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Job history", systemImage: "clock.arrow.circlepath").font(.title2.bold())
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Finished jobs").font(.caption).foregroundStyle(.secondary)
                    Text("\(history.finishedCount)").font(.title2.bold()).monospacedDigit()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Recorded finished job time").font(.caption).foregroundStyle(.secondary)
                    Text(jobDurationText(history.finishedTime)).font(.title2.bold()).monospacedDigit()
                }
                Spacer()
            }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            Text("Recorded by HanBurn on this Mac. USB completion means the commands were acknowledged. The T1 does not report laser-on lifetime.")
                .font(.caption).foregroundStyle(.secondary)
            if history.records.isEmpty {
                Text("Jobs will appear here after you start engraving with HanBurn.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 280)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(history.records) { job in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(job.name).font(.headline).lineLimit(1)
                                    Spacer()
                                    Text(job.outcome.rawValue).font(.callout.weight(.medium))
                                        .foregroundStyle(job.outcome.finished ? Color.green : .secondary)
                                }
                                HStack {
                                    Text(job.startedAt.formatted(date: .abbreviated, time: .shortened))
                                    Text("• \(job.connection)")
                                    Spacer()
                                    Text(job.duration.map(jobDurationText) ?? "—").monospacedDigit()
                                }.font(.caption).foregroundStyle(.secondary)
                                HStack(spacing: 12) {
                                    if let power = job.peakPower { Text("Max programmed S\(power.formatted(.number.precision(.fractionLength(0...1))))") }
                                    if let feed = job.maxFeed { Text("Max programmed F\(feed.formatted(.number.precision(.fractionLength(0...1))))") }
                                    Text("\(job.lineCount) lines")
                                    if let sd = job.sdFilename { Text("SD: \(sd)").lineLimit(1) }
                                }.font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 9)
                            Divider()
                        }
                    }.padding(.horizontal, 6)
                }.frame(minHeight: 280)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 670)
    }
}
