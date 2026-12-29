import Foundation

struct T1WiFiNetwork: Identifiable, Equatable {
    let ssid: String
    let signal: Int?
    let isProtected: Bool?

    var id: String { ssid }

    var description: String {
        [signal.map { "\($0)%" }, isProtected.map { $0 ? "Secured" : "Open" }]
            .compactMap { $0 }.joined(separator: " • ")
    }
}

enum T1ControllerInfo {
    static func firmwareVersion(in reply: String) -> String? {
        if let range = reply.range(of: #"\[V\d+\.\d+[^\]\r\n]*\]"#, options: .regularExpression) {
            return String(reply[range].dropFirst().dropLast())
        }
        if let range = reply.range(of: #"\[VER:[^\]\r\n]+\]"#, options: .regularExpression) {
            let version = reply[range].dropFirst(5).dropLast().trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return "GRBL " + version
        }
        return nil
    }

    static func wifiNetworks(in reply: String) throws -> [T1WiFiNetwork] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let payload = try JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any],
              let rows = payload["AP_LIST"] as? [[String: Any]] else {
            throw CocoaError(.coderReadCorrupt)
        }
        var bySSID: [String: T1WiFiNetwork] = [:]
        for row in rows {
            guard let ssid = row["SSID"] as? String, !ssid.isEmpty else { continue }
            let rawSignal = (row["SIGNAL"] as? String).flatMap(Int.init) ?? (row["SIGNAL"] as? Int)
            let signal = rawSignal.flatMap { (0...100).contains($0) ? $0 : nil }
            let protected = (row["IS_PROTECTED"] as? String).flatMap(Int.init) ?? (row["IS_PROTECTED"] as? Int)
            let network = T1WiFiNetwork(ssid: ssid, signal: signal, isProtected: protected.map { $0 != 0 })
            if let existing = bySSID[ssid], (existing.signal ?? -1) >= (signal ?? -1) { continue }
            bySSID[ssid] = network
        }
        return bySSID.values.sorted {
            let lhs = $0.signal ?? -1, rhs = $1.signal ?? -1
            return lhs == rhs ? $0.ssid.localizedStandardCompare($1.ssid) == .orderedAscending : lhs > rhs
        }
    }
}
