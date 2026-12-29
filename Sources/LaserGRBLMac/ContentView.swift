import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let laserGRBLGCode = UTType(exportedAs: "com.codex.lasergrbl.gcode")
}

struct ContentView: View {
    @ObservedObject var model: LaserModel

    private var versionLabel: String {
        if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            return "v\(version)"
        }
        return "Development"
    }

    private var printerConnectionBadge: some View {
        let color: Color = model.printerConnected ? .green : .red
        return HStack(spacing: 7) {
            Image(systemName: model.printerConnected ? "checkmark.circle.fill" : "xmark.circle.fill")
            Text(model.printerConnected ? "Connected" : "Not Connected")
                .fontWeight(.semibold)
        }
        .font(.callout)
        .foregroundStyle(color)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(color.opacity(0.13), in: Capsule())
        .accessibilityLabel(model.printerConnected ? "Printer connected" : "Printer not connected")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "scope").font(.system(size: 22, weight: .semibold)).foregroundStyle(.orange)
                Text("HanBurn").font(.title2.bold())
                Text(versionLabel).font(.caption.weight(.semibold)).monospacedDigit().padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                Spacer()
                Picker("Connection", selection: $model.connectionMode) {
                    ForEach(ConnectionMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }.labelsHidden().frame(width: 116).disabled(model.connected || model.connecting)
                if model.connectionMode == .usb {
                    Picker("Serial port", selection: $model.selectedPort) {
                        if model.portNames.isEmpty { Text("No serial ports").tag("") }
                        ForEach(model.portNames, id: \.self) { Text($0).tag($0) }
                    }.frame(width: 200).disabled(model.connected || model.connecting)
                    Button { model.refreshPorts() } label: { Image(systemName: "arrow.clockwise") }
                        .help("Refresh serial ports").disabled(model.connected || model.connecting)
                } else {
                    TextField("T1 address", text: $model.wifiHost)
                        .frame(width: 126).disabled(model.connected || model.connecting)
                        .help("T1 Wi-Fi address")
                    TextField("Port", text: $model.wifiPort)
                        .frame(width: 54).disabled(model.connected || model.connecting)
                        .help("GRBL TCP port")
                }
                Button("Wi-Fi Setup…") { model.showWiFiSetup = true }
                    .help("Configure the T1's home network over USB")
                    .disabled(model.connected || model.connecting)
                Button(model.connecting ? "Cancel" : model.connected ? "Disconnect" : "Connect") { model.toggleConnection() }
                    .buttonStyle(.borderedProminent).tint(model.connected || model.connecting ? .gray : .green)
            }.padding(16)
            HStack(spacing: 12) {
                printerConnectionBadge
                if model.connecting || (model.connected && !model.printerConnected) {
                    Text(model.connecting ? "Connecting…" : "Waiting for printer reply…")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if model.printerConnected {
                    if let firmware = model.firmwareVersion {
                        Label("Firmware \(firmware)", systemImage: "cpu")
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize(horizontal: true, vertical: false).help("T1 firmware: \(firmware)")
                    } else if model.readingFirmware {
                        Text("Reading firmware…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.connectionMode == .wifi {
                    Label("Wi-Fi jobs use the T1’s SD card.", systemImage: "wifi")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Reconnect to home Wi-Fi…") { model.showHomeReconnect = true }
                        .help("Reactivate the saved home network after power-up, without USB")
                        .disabled(model.connected || model.connecting)
                } else if model.selectedPort.localizedCaseInsensitiveContains("QR380A") {
                    Label("Hanboost T1 Bluetooth serial selected • Experimental connection", systemImage: "bluetooth")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.padding(.horizontal, 18).padding(.bottom, 8)
            Divider()

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.selectedSDFile == nil ? "JOB FILE" : "SD CARD FILE").font(.caption2.bold()).foregroundStyle(.secondary)
                            Text(model.fileName).lineLimit(1).truncationMode(.middle).font(.headline)
                        }
                        Spacer()
                        if model.connectionMode == .wifi {
                            Button("SD card…") { model.showSDCard = true }
                                .disabled(!model.canBrowseSDCard)
                        }
                        Button("Design…") { model.showDesignStudio = true }.disabled(model.isSending)
                        Button("Save G-code…") { model.saveGCode() }.disabled(model.lines.isEmpty)
                        Button("Open G-code…") { model.showImporter = true }.disabled(model.isSending)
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
                    HStack {
                        Text("Machine controls").font(.title3.bold())
                        Spacer()
                        Button("History…") { model.showJobHistory = true }
                        Menu("Tools") {
                            Button("Diagnostics…") { model.showDiagnostics = true }
                            Divider()
                            Button("Reset controller", role: .destructive) { model.reset() }
                                .disabled(!model.connected || model.isSending)
                        }.fixedSize()
                    }
                    HStack(spacing: 10) {
                        Button { model.showHomingPrompt = true } label: { Label("Start job", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent).tint(.orange).disabled(!model.printerConnected || !model.controllerReady || model.readingFirmware || model.lines.isEmpty || model.isSending || model.jobBlocked)
                        Button { model.hold() } label: { Label("Hold", systemImage: "pause.fill") }.disabled(!model.connected)
                        Button { model.resume() } label: { Label("Resume", systemImage: "playpause.fill") }.disabled(!model.printerConnected)
                    }
                    GroupBox("Head control") {
                        HStack {
                            Grid(alignment: .center, horizontalSpacing: 14, verticalSpacing: 5) {
                                GridRow {
                                    jogButton("arrow.up", x: 0, y: 1)
                                        .gridColumnAlignment(.center)
                                    HStack(spacing: 6) {
                                        Text("Step")
                                        Picker("Step", selection: $model.jogStepMM) {
                                            Text("1 mm").tag(1.0)
                                            Text("5 mm").tag(5.0)
                                            Text("10 mm").tag(10.0)
                                            Text("25 mm").tag(25.0)
                                        }.labelsHidden().frame(width: 82)
                                    }.gridColumnAlignment(.leading)
                                }
                                GridRow {
                                    HStack(spacing: 5) {
                                        jogButton("arrow.left", x: -1, y: 0)
                                        Image(systemName: "scope").foregroundStyle(.secondary).frame(width: 34, height: 30)
                                        jogButton("arrow.right", x: 1, y: 0)
                                    }
                                    Button { model.home() } label: { Label("Home", systemImage: "house") }
                                        .disabled(!headControlsAvailable)
                                }
                                GridRow {
                                    jogButton("arrow.down", x: 0, y: -1)
                                    Text("XY jog • 500 mm/min").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    if let reason = model.startDisabledReason {
                        Text("Start unavailable: \(reason)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if model.isSending {
                        Button(role: .destructive) { model.reset() } label: { Label("Stop job", systemImage: "stop.fill") }
                            .help("Stop the current job by soft-resetting the controller.")
                            .disabled(!model.connected)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Job progress").font(.headline)
                            Spacer()
                            Text(model.connectionMode == .wifi ? "\(Int(model.jobProgress * 100))%" : "\(model.sent) / \(model.lines.count)")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                        ProgressView(value: model.jobProgress)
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
                            .labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width: 150)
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
                Text(model.connectionMode == .wifi ? "T1 Wi-Fi • \(model.wifiHost):\(model.wifiPort)" : "USB / Serial").font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(model.connectionMode == .wifi ? "GRBL • TCP \(model.wifiPort) • SD upload" : "GRBL • 115200 baud • 8-N-1")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 16).padding(.vertical, 8)
        }
        .fileImporter(isPresented: $model.showImporter, allowedContentTypes: [gCodeContentType], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { model.load(url: url) }
        }
        .sheet(isPresented: $model.showDesignStudio) {
            DesignStudio(draft: model.designDraft) { gcode, name in model.useGeneratedGCode(gcode, fileName: name) }
        }
        .sheet(isPresented: $model.showJobHistory) {
            JobHistoryView(history: model.jobHistory)
        }
        .sheet(isPresented: $model.showDiagnostics) {
            DiagnosticsView(model: model)
        }
        .sheet(isPresented: $model.showSDCard) {
            T1SDCardView(host: model.wifiHost, history: model.jobHistory) { file, data in
                model.loadSDCardFile(file, data: data)
            }
        }
        .sheet(isPresented: $model.showWiFiSetup) {
            T1NetworkSetupView { address, port in
                model.useWiFiAddress(address, port: port)
                model.status = "T1 address saved. Connect your Mac to the same network and click Connect."
            }
        }
        .sheet(isPresented: $model.showHomeReconnect) {
            T1HomeReconnectView(savedHost: model.savedHomeHost, savedPort: model.savedHomePort) { address, port in
                model.useWiFiAddress(address, port: port)
                model.toggleConnection()
            }
        }
        .alert("Check machine position", isPresented: $model.showHomingPrompt) {
            Button("Cancel", role: .cancel) { }
            Button("Home now") { model.home() }
            Button("I’ve homed it — start") { model.start() }
        } message: {
            Text("HanBurn can’t reliably detect whether the T1 has completed homing. Use Home now to send $H, then start the job again, or confirm that you have already homed and positioned the machine. Jobs use the controller’s current work zero.")
        }
    }

    private var headControlsAvailable: Bool {
        model.printerConnected && model.controllerReady && !model.readingFirmware && !model.isSending && !model.jobBlocked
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

struct PreviewCanvas: View {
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
