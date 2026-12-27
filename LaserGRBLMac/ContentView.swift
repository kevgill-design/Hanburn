import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let laserGRBLGCode = UTType(exportedAs: "com.codex.lasergrbl.gcode")
}

struct ContentView: View {
    @ObservedObject var model: LaserModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "scope").font(.system(size: 22, weight: .semibold)).foregroundStyle(.orange)
                Text("HanBurn").font(.title2.bold())
                Text("macOS").font(.caption.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                Spacer()
                Picker("Serial port", selection: $model.selectedPort) {
                    if model.portNames.isEmpty { Text("No serial ports").tag("") }
                    ForEach(model.portNames, id: \.self) { Text($0).tag($0) }
                }.frame(width: 230)
                Button { model.refreshPorts() } label: { Image(systemName: "arrow.clockwise") }.help("Refresh serial ports")
                Button(model.connected ? "Disconnect" : "Connect") { model.toggleConnection() }
                    .buttonStyle(.borderedProminent).tint(model.connected ? .gray : .green)
            }.padding(16)
            if model.selectedPort.localizedCaseInsensitiveContains("QR380A") {
                Label("Hanboost T1 Bluetooth serial selected • Experimental connection", systemImage: "bluetooth")
                    .font(.caption).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 18).padding(.bottom, 8)
            }
            Divider()

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("JOB FILE").font(.caption2.bold()).foregroundStyle(.secondary)
                            Text(model.fileName).lineLimit(1).truncationMode(.middle).font(.headline)
                        }
                        Spacer()
                        Button("Design…") { model.showDesignStudio = true }
                        Button("Save G-code…") { model.saveGCode() }.disabled(model.lines.isEmpty)
                        Button("Open G-code…") { model.showImporter = true }
                    }
                    PreviewCanvas(motions: model.motions)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
                    HStack {
                        Label("\(max(0, model.motions.count - 1)) plotted moves", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        Spacer()
                        Text("Preview supports basic XY G0/G1 moves").foregroundStyle(.secondary)
                    }.font(.caption)
                }.padding(18).frame(minWidth: 460)

                Divider()
                ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Machine controls").font(.title3.bold())
                    HStack(spacing: 10) {
                        Button { model.start() } label: { Label("Start job", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent).tint(.orange).disabled(!model.connected || !model.controllerReady || model.lines.isEmpty || model.isSending || model.jobBlocked)
                        Button { model.hold() } label: { Label("Hold", systemImage: "pause.fill") }.disabled(!model.connected)
                        Button { model.resume() } label: { Label("Resume", systemImage: "playpause.fill") }.disabled(!model.connected)
                    }
                    GroupBox("Head control") {
                        HStack(alignment: .center, spacing: 14) {
                            VStack(spacing: 5) {
                                jogButton("arrow.up", x: 0, y: 1)
                                HStack(spacing: 5) {
                                    jogButton("arrow.left", x: -1, y: 0)
                                    Image(systemName: "scope").foregroundStyle(.secondary).frame(width: 34, height: 30)
                                    jogButton("arrow.right", x: 1, y: 0)
                                }
                                jogButton("arrow.down", x: 0, y: -1)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Picker("Step", selection: $model.jogStepMM) {
                                    Text("1 mm").tag(1.0)
                                    Text("5 mm").tag(5.0)
                                    Text("10 mm").tag(10.0)
                                    Text("25 mm").tag(25.0)
                                }.frame(width: 90)
                                Button { model.home() } label: { Label("Home", systemImage: "house") }
                                    .disabled(!headControlsAvailable)
                                Text("XY jog • 500 mm/min").font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    if let reason = model.startDisabledReason {
                        Text("Start unavailable: \(reason)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button(role: .destructive) { model.reset() } label: { Label("Reset controller", systemImage: "stop.fill") }.disabled(!model.connected)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text("Job progress").font(.headline); Spacer(); Text("\(model.sent) / \(model.lines.count)").monospacedDigit().foregroundStyle(.secondary) }
                        ProgressView(value: model.lines.isEmpty ? 0 : Double(model.sent) / Double(model.lines.count))
                        HStack {
                            Text("Elapsed \(durationText(model.elapsedJobSeconds))")
                            Spacer()
                            Text("About \(durationText(model.estimatedRemainingSeconds)) left")
                        }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    GroupBox("Status") { Text(model.status).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(.vertical, 3) }
                    GroupBox {
                        ScrollViewReader { proxy in
                            ScrollView {
                                Text(consoleText.isEmpty ? (model.console.isEmpty ? "G-code commands will appear here." : "No G-code commands yet.") : consoleText)
                                    .font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                                    .lineSpacing(0).fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled).id("console-bottom")
                            }.frame(height: 160).onChange(of: model.console) { _ in proxy.scrollTo("console-bottom", anchor: .bottom) }
                        }
                    } label: {
                        HStack {
                            Text("Controller console")
                            Spacer()
                            Picker("Console view", selection: $model.consoleDisplayMode) {
                                ForEach(ConsoleDisplayMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented).controlSize(.small).frame(width: 150)
                            Button("Clear") { model.clearConsole() }
                                .controlSize(.small).disabled(model.console.isEmpty)
                        }
                    }
                    Spacer(minLength: 0)
                    Label("Laser jobs require active supervision. Check the work area and emergency stop before starting.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Label("No automatic homing. Jobs use the controller's current work zero.", systemImage: "scope")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(18).frame(width: 390, alignment: .topLeading)
                }.frame(width: 390)
            }
            Divider()
            HStack {
                Circle().fill(model.connected ? .green : .gray).frame(width: 8, height: 8)
                Text(model.connected ? "Connected" : "Disconnected").font(.caption)
                Spacer()
                Text("GRBL • 115200 baud • 8-N-1").font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
        .fileImporter(isPresented: $model.showImporter, allowedContentTypes: [gCodeContentType], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { model.load(url: url) }
        }
        .sheet(isPresented: $model.showDesignStudio) {
            DesignStudio(draft: model.designDraft) { gcode, name in model.useGeneratedGCode(gcode, fileName: name) }
        }
    }

    private var headControlsAvailable: Bool {
        model.connected && model.controllerReady && !model.isSending && !model.jobBlocked
    }

    private var gCodeContentType: UTType {
        .laserGRBLGCode
    }

    private func durationText(_ duration: Double) -> String {
        let total = max(0, Int(duration.rounded()))
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
                         : String(format: "%d:%02d", minutes, seconds)
    }

    private var consoleText: String {
        guard model.consoleDisplayMode == .commands else { return model.console }
        return model.console.split(whereSeparator: \.isNewline)
            .filter { $0.hasPrefix("> ") }
            .joined(separator: "\n")
    }

    private func jogButton(_ symbol: String, x: Double, y: Double) -> some View {
        Button { model.jog(x: x, y: y, step: model.jogStepMM) } label: {
            Image(systemName: symbol).frame(width: 34, height: 30)
        }
        .buttonStyle(.bordered)
        .disabled(!headControlsAvailable)
        .help("Jog \(symbol) by \(Int(model.jogStepMM)) mm")
    }
}

private struct PreviewCanvas: View {
    let motions: [Motion]
    var body: some View {
        GeometryReader { geometry in
            let points = motions
            Canvas { context, size in
                let side = min(size.width, size.height) - 36
                let work = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
                func point(_ motion: Motion) -> CGPoint {
                    CGPoint(x: work.minX + motion.x / 55 * side, y: work.maxY - motion.y / 55 * side)
                }
                var grid = Path()
                for index in 0...11 {
                    let offset = side * CGFloat(index) / 11
                    grid.move(to: CGPoint(x: work.minX + offset, y: work.minY))
                    grid.addLine(to: CGPoint(x: work.minX + offset, y: work.maxY))
                    grid.move(to: CGPoint(x: work.minX, y: work.minY + offset))
                    grid.addLine(to: CGPoint(x: work.maxX, y: work.minY + offset))
                }
                context.stroke(grid, with: .color(.gray.opacity(0.12)), lineWidth: 0.6)
                context.stroke(Path(work), with: .color(.gray.opacity(0.5)), lineWidth: 1)
                guard points.count > 1 else { return }
                var cut = Path()
                var rapid = Path()
                for i in 1..<points.count {
                    var segment = Path()
                    segment.move(to: point(points[i - 1]))
                    segment.addLine(to: point(points[i]))
                    if points[i].rapid { rapid.addPath(segment) } else { cut.addPath(segment) }
                }
                context.stroke(rapid, with: .color(.gray.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                context.stroke(cut, with: .color(.orange), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }

}
