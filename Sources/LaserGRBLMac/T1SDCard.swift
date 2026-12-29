import SwiftUI

struct T1SDFile: Decodable, Identifiable, Hashable {
    let name: String
    let size: String
    let datetime: String?
    var fileDate: String? {
        guard let value = datetime?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
    var id: String { name }
    var isSafeFilename: Bool {
        !name.isEmpty && name != "." && name != ".." &&
            name.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
    }
}

enum T1SDCardError: LocalizedError {
    case invalidURL, invalidListing, invalidFile, changed
    var errorDescription: String? {
        switch self {
        case .invalidURL: "Invalid T1 web address."
        case .invalidListing: "The T1 did not return an SD card file list."
        case .invalidFile: "The T1 did not return a readable G-code file."
        case .changed: "The SD file has changed since it was previewed. Open it again before starting."
        }
    }
}

enum T1SDCard {
    private struct Listing: Decodable {
        let status: String
        let files: [T1SDFile]
    }

    private static func url(host: String, path: String, query: [URLQueryItem] = []) throws -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        components.path = path
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw T1SDCardError.invalidURL }
        return url
    }

    static func list(host: String) async throws -> [T1SDFile] {
        let url = try url(host: host, path: "/upload", query: [
            URLQueryItem(name: "action", value: "list"), URLQueryItem(name: "filename", value: "all"),
            URLQueryItem(name: "path", value: "/")
        ])
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let listing = try? JSONDecoder().decode(Listing.self, from: data), listing.status == "Ok" else {
            throw T1SDCardError.invalidListing
        }
        return listing.files.filter { file in
            let ext = (file.name as NSString).pathExtension.lowercased()
            return file.isSafeFilename && ["nc", "gcode", "gc"].contains(ext)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func download(host: String, file: T1SDFile) async throws -> Data {
        guard file.isSafeFilename else { throw T1SDCardError.invalidFile }
        let url = try url(host: host, path: "/SD/" + file.name)
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.mimeType?.lowercased() != "text/html",
              !data.isEmpty, data.count <= 8 * 1024 * 1024,
              let text = String(data: data, encoding: .utf8), !text.isEmpty,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") else {
            throw T1SDCardError.invalidFile
        }
        return data
    }
}

@MainActor
private final class SDCardBrowserState: ObservableObject {
    @Published var files: [T1SDFile] = []
    @Published var selection: T1SDFile.ID?
    @Published var busy = false
    @Published var message = "Reading the T1’s SD card…"
    @Published var previewLoading = false
    @Published var previewID: String?
    var previewRequest: UUID?
    @Published var previewData: Data?
    @Published var previewMotions: [Motion] = []
    @Published var previewMessage = "Select a file to preview its G-code."
    @Published var lastPrint: Date?

    func clearPreview() {
        previewRequest = nil; previewID = nil; previewData = nil; previewMotions = []; lastPrint = nil
    }
}

struct T1SDCardView: View {
    @Environment(\.dismiss) private var dismiss
    let host: String
    @ObservedObject var history: JobHistoryStore
    let onLoad: (T1SDFile, Data) -> Void
    @StateObject private var state = SDCardBrowserState()

    private var selectedFile: T1SDFile? { state.files.first(where: { $0.id == state.selection }) }
    private var canLoad: Bool { !state.busy && !state.previewLoading && state.previewData != nil && state.previewID == state.selection }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("T1 SD card files", systemImage: "sdcard").font(.title2.bold())
            Text("Select a file to see its preview and print history. Load it to the main window when you are ready.")
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 14) {
                List(selection: $state.selection) {
                    ForEach(state.files) { file in
                        VStack(alignment: .leading, spacing: 4) {
                            Label(file.name, systemImage: "doc.text").lineLimit(1)
                            Text(file.size).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }.padding(.vertical, 3).tag(file.id)
                    }
                }.frame(width: 286, height: 365)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(selectedFile?.name ?? "G-code preview").font(.headline).lineLimit(1)
                        Spacer()
                        if state.previewLoading { ProgressView().controlSize(.small) }
                    }
                    ZStack {
                        PreviewCanvas(motions: state.previewMotions)
                        if state.previewMotions.count < 2 {
                            Text(state.previewMessage).font(.callout).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center).padding(10).background(.background, in: RoundedRectangle(cornerRadius: 7))
                        }
                    }.frame(height: 230).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                    if let file = selectedFile {
                        HStack {
                            Text("SD file date").foregroundStyle(.secondary)
                            Spacer()
                            Text(file.fileDate ?? "Not reported by T1")
                        }.font(.caption)
                        HStack {
                            Text("Last confirmed HanBurn print").foregroundStyle(.secondary)
                            Spacer()
                            Text(state.lastPrint?.formatted(date: .abbreviated, time: .shortened) ?? "No record")
                        }.font(.caption)
                    }
                    Text(state.previewMotions.count > 1 ? "\(state.previewMotions.count - 1) plotted moves • Basic XY G0/G1 preview" : state.previewMessage)
                        .font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
            }
            HStack {
                if state.busy { ProgressView().controlSize(.small) }
                Text(state.message).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            HStack {
                Button("Refresh") { Task { await refresh() } }.disabled(state.busy)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction).disabled(state.busy)
                Button("Load job") {
                    guard let file = selectedFile, let data = state.previewData, canLoad else { return }
                    onLoad(file, data); dismiss()
                }.buttonStyle(.borderedProminent).disabled(!canLoad)
            }
        }.padding(24).frame(width: 820)
            .task { await refresh() }
            .task(id: state.selection) { await previewSelection() }
            .interactiveDismissDisabled(state.busy)
    }

    private func refresh() async {
        guard !state.busy else { return }
        state.busy = true
        defer { state.busy = false }
        state.selection = nil; state.clearPreview()
        do {
            state.files = try await T1SDCard.list(host: host)
            guard !Task.isCancelled else { return }
            state.message = state.files.isEmpty ? "No supported G-code files found." : "\(state.files.count) G-code files available."
            state.selection = state.files.first?.id
        } catch { state.message = error.localizedDescription }
    }

    private func previewSelection() async {
        state.clearPreview()
        guard let file = selectedFile else {
            state.previewLoading = false; state.previewMessage = "Select a file to preview its G-code."
            return
        }
        let requestID = UUID()
        state.previewRequest = requestID
        state.previewID = file.id
        state.previewLoading = true
        state.previewMessage = "Downloading preview…"
        defer { if state.previewRequest == requestID { state.previewLoading = false } }
        do {
            let data = try await T1SDCard.download(host: host, file: file)
            guard !Task.isCancelled, state.previewRequest == requestID, state.selection == file.id,
                  let text = String(data: data, encoding: .utf8) else { return }
            let commands = GCodePreview.commandLines(in: text)
            guard !commands.isEmpty else { throw T1SDCardError.invalidFile }
            state.previewData = data
            state.previewMotions = GCodePreview.parse(commands)
            state.lastPrint = history.lastPrintDate(filename: file.name, data: data)
            state.previewMessage = state.previewMotions.count > 1 ? "Preview ready." : "No supported XY moves to plot."
        } catch {
            guard !Task.isCancelled, state.previewRequest == requestID, state.selection == file.id else { return }
            state.previewMessage = error.localizedDescription
        }
    }
}
