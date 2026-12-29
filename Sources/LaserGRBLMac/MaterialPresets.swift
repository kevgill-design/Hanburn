import SwiftUI

struct SavedMaterialPreset: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var power: Double
    var speed: Double
}

@MainActor
final class MaterialPresetStore: ObservableObject {
    @Published private(set) var presets: [SavedMaterialPreset]
    private let defaults: UserDefaults
    private static let key = "HanBurn.CustomMaterialPresets.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        presets = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([SavedMaterialPreset].self, from: $0) } ?? []
    }

    func save(name: String, power: Double, speed: Double, replacing id: UUID? = nil) throws -> SavedMaterialPreset {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw MaterialPresetError.emptyName }
        guard !presets.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }) else {
            throw MaterialPresetError.duplicateName
        }
        guard (10...1000).contains(power), (100...1000).contains(speed) else { throw MaterialPresetError.invalidSettings }
        let preset = SavedMaterialPreset(id: id ?? UUID(), name: clean, power: power, speed: speed)
        if let id, let index = presets.firstIndex(where: { $0.id == id }) { presets[index] = preset }
        else { presets.append(preset) }
        presets.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        persist()
        return preset
    }

    func delete(_ id: UUID) {
        presets.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: Self.key) }
    }
}

private enum MaterialPresetError: LocalizedError {
    case emptyName, duplicateName, invalidSettings
    var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a name for the preset."
        case .duplicateName: "A custom preset with that name already exists. Choose another name or update the existing one."
        case .invalidSettings: "Choose power and speed within the supported ranges."
        }
    }
}

@MainActor
private final class PresetEditorState: ObservableObject {
    @Published var name = ""
    @Published var selectedID: UUID?
    @Published var message = ""
}

struct MaterialPresetsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var draft: DesignDraft
    @ObservedObject var store: MaterialPresetStore
    @StateObject private var state = PresetEditorState()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Custom material presets", systemImage: "square.and.pencil").font(.title2.bold())
            Text("Save the power and speed currently selected in the design workspace.")
                .foregroundStyle(.secondary)
            HStack {
                Label("S\(Int(draft.maxPower))", systemImage: "bolt.fill")
                Spacer()
                Label("\(Int(draft.feedRate)) mm/min", systemImage: "speedometer")
            }.font(.headline).padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            TextField("Preset name", text: $state.name).textFieldStyle(.roundedBorder)
            HStack {
                Button("Save new preset") { save(replacing: nil) }
                    .buttonStyle(.borderedProminent).disabled(state.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Update selected") { save(replacing: state.selectedID) }.disabled(state.selectedID == nil)
            }
            Text("Saved presets").font(.headline)
            List(selection: $state.selectedID) {
                ForEach(store.presets) { preset in
                    HStack {
                        Text(preset.name)
                        Spacer()
                        Text("S\(Int(preset.power)) • \(Int(preset.speed)) mm/min").font(.caption).foregroundStyle(.secondary)
                    }.tag(preset.id)
                }
            }.frame(minHeight: 170)
                .onChange(of: state.selectedID) { id in
                    if let preset = store.presets.first(where: { $0.id == id }) { state.name = preset.name }
                }
            if !state.message.isEmpty { Text(state.message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Delete selected", role: .destructive) {
                    guard let id = state.selectedID else { return }
                    store.delete(id)
                    if draft.selectedCustomMaterialID == id { draft.selectedCustomMaterialID = nil }
                    state.selectedID = nil; state.name = ""; state.message = "Preset deleted."
                }.disabled(state.selectedID == nil)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 480)
    }

    private func save(replacing id: UUID?) {
        do {
            let preset = try store.save(name: state.name, power: draft.maxPower, speed: draft.feedRate, replacing: id)
            draft.materialPreset = .custom
            draft.selectedCustomMaterialID = preset.id
            state.selectedID = preset.id
            state.message = "Saved \(preset.name). Choose it from the Material menu in any design."
        } catch { state.message = error.localizedDescription }
    }
}

struct MaterialPresetPicker: View {
    @ObservedObject var draft: DesignDraft
    @ObservedObject var store: MaterialPresetStore

    var body: some View {
        Picker("Material starting point", selection: Binding(get: { draft.materialSelection }, set: { draft.selectMaterial($0) })) {
            ForEach(MaterialPreset.allCases) { preset in
                Text(preset.rawValue).tag("builtin-" + preset.rawValue)
            }
            if !store.presets.isEmpty {
                Divider()
                ForEach(store.presets) { preset in
                    Text(preset.name).tag("saved-" + preset.id.uuidString)
                }
            }
        }.labelsHidden().pickerStyle(.menu)
    }
}
