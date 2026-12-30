// SPDX-License-Identifier: AGPL-3.0-or-later
import AVKit
import Foundation
import UIKit
import SwiftUI

@main
struct RelayWaveLabApp: App {
    var body: some Scene {
        WindowGroup { LabView() }
    }
}

@MainActor
final class LabModel: ObservableObject {
    @Published var input = ""
    @Published var engineState: Int32 = 0
    @Published var message = "Start the built-in engine to test an authorized Ace Stream."
    let player = AVPlayer()
    private var itemObservation: NSKeyValueObservation?

    init() { player.allowsExternalPlayback = true }

    var engineLabel: String {
        switch engineState {
        case 1: return "Starting"
        case 2: return "Running"
        case 3: return "Stopping"
        case -1: return "Failed"
        default: return "Stopped"
        }
    }

    var engineActive: Bool { [1, 2, 3].contains(engineState) }
    var canPlay: Bool { engineState == 2 && !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func refresh() {
        let current = rw_engine_status()
        guard current != engineState else { return }
        engineState = current
        switch current {
        case 2: message = "Engine ready on this iPhone. Paste an Ace Stream ID."
        case -1:
            var bytes = [UInt8](repeating: 0, count: 2048)
            let count = bytes.withUnsafeMutableBufferPointer {
                rw_engine_error($0.baseAddress, $0.count)
            }
            message = "Engine error: " + String(decoding: bytes.prefix(count), as: UTF8.self)
            stopPlayback()
        case 0:
            message = "Engine stopped."
            stopPlayback()
        default: break
        }
    }

    func startEngine() {
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            var directory = support.appendingPathComponent("Outpace", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let result = directory.path.withCString { rw_engine_start($0) }
            message = result == 0 ? "Starting the native engine…" : "Engine start returned \(result)."
            refresh()
        } catch { message = error.localizedDescription }
    }

    func stopEngine() {
        stopPlayback()
        rw_engine_stop()
        message = "Stopping engine…"
        refresh()
    }

    func stopPlayback() {
        itemObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    func play() {
        guard engineState == 2 else { return }
        var id = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.lowercased().hasPrefix("acestream://") { id = String(id.dropFirst("acestream://".count)) }
        guard id.utf8.count == 40, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { message = "Enter a 40-character hexadecimal Ace Stream ID."; return }
        guard let url = URL(string: "http://127.0.0.1:6878/streams/ace/\(id.lowercased()).m3u8") else { return }
        stopPlayback()
        message = "Finding peers and buffering. This may take a minute or longer."
        let item = AVPlayerItem(url: url)
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === observed else { return }
                if observed.status == .readyToPlay { self.message = "Stream ready." }
                if observed.status == .failed {
                    self.message = observed.error?.localizedDescription ?? "The stream could not be played."
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }
}

struct LabView: View {
    @StateObject private var model = LabModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Built-in Outpace").font(.headline)
                            Text(model.engineLabel).font(.subheadline)
                                .foregroundStyle(model.engineState == 2 ? Color.green : Color.secondary)
                        }
                        Spacer()
                        Button(model.engineActive ? "Stop engine" : "Start engine") {
                            if model.engineActive { model.stopEngine() }
                            else { model.startEngine() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.engineState == 3)
                    }
                    TextField("Ace Stream ID or link", text: $model.input)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .textFieldStyle(.roundedBorder)
                    VideoPlayer(player: model.player)
                        .aspectRatio(16/9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    HStack {
                        Button { model.play() } label: {
                            Label("Play", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.canPlay)
                        Button { model.stopPlayback() } label: { Label("Stop", systemImage: "stop.fill") }
                            .buttonStyle(.bordered)
                        RoutePicker().frame(width: 44, height: 44)
                            .accessibilityLabel("AirPlay")
                    }
                    Text(model.message).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Experimental • Public unencrypted streams only. Keep the app open. AirPlay is experimental; Chromecast is not included in this lab.")
                        .font(.footnote).foregroundStyle(.secondary)
                }.padding()
            }
            .navigationTitle("RelayWave Lab")
        }
        .task {
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background && model.engineActive { model.stopEngine() }
        }
    }
}

struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
