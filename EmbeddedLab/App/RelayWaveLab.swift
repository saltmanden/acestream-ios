// SPDX-License-Identifier: AGPL-3.0-or-later
import AVKit
import AVFoundation
import Darwin
import Foundation
import UIKit
import SwiftUI

@main
struct RelayWaveLabApp: App {
    var body: some Scene {
        WindowGroup { LabView() }
    }
}

private struct WiFiAddress {
    let ip: String
    let mask: String

    // en0 is the conventional iPhone Wi-Fi interface. Never select a cellular,
    // VPN, public or wildcard address as a fallback.
    static func current() -> WiFiAddress? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(first) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            let item = entry.pointee
            cursor = item.ifa_next
            guard String(cString: item.ifa_name) == "en0",
                  let address = item.ifa_addr, let netmask = item.ifa_netmask,
                  address.pointee.sa_family == UInt8(AF_INET),
                  netmask.pointee.sa_family == UInt8(AF_INET),
                  let ip = numericAddress(address), let mask = numericAddress(netmask) else { continue }
            let octets = ip.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4 else { continue }
            let isPrivate = octets[0] == 10 ||
                (octets[0] == 172 && (16...31).contains(octets[1])) ||
                (octets[0] == 192 && octets[1] == 168)
            if isPrivate { return WiFiAddress(ip: ip, mask: mask) }
        }
        return nil
    }

    private static func numericAddress(_ address: UnsafePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = host.withUnsafeMutableBufferPointer { buffer in
            getnameinfo(address, socklen_t(MemoryLayout<sockaddr_in>.size),
                buffer.baseAddress, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST)
        }
        return status == 0 ? String(cString: host) : nil
    }
}

@MainActor
final class LabModel: ObservableObject {
    @Published var input = ""
    @Published var engineState: Int32 = 0
    @Published var message = "Start the built-in engine to test an authorized Ace Stream."
    @Published var airPlayVideo = false
    @Published private(set) var hasPlayback = false
    @Published private(set) var sharingVideo = false
    @Published private(set) var externalVideoActive = false
    @Published private(set) var receiverRequests: UInt32 = 0

    let player = AVPlayer()
    private var itemObservation: NSKeyValueObservation?

    init() {
        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
    }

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
        if current != engineState {
            engineState = current
            switch current {
            case 2: message = "Engine ready on this iPhone. Paste an Ace Stream ID."
            case -1:
                var bytes = [UInt8](repeating: 0, count: 2048)
                let count = bytes.withUnsafeMutableBufferPointer {
                    rw_engine_error($0.baseAddress, $0.count)
                }
                stopPlayback()
                message = "Engine error: " + String(decoding: bytes.prefix(count), as: UTF8.self)
            case 0:
                stopPlayback()
                message = "Engine stopped."
            default: break
            }
        }
        let external = player.isExternalPlaybackActive
        if externalVideoActive != external { externalVideoActive = external }
        if sharingVideo {
            if rw_airplay_active() == 0 {
                stopPlayback()
                message = "AirPlay video relay stopped. Check your Wi-Fi connection and try again."
                return
            }
            let requests = rw_airplay_remote_requests()
            if requests != receiverRequests { receiverRequests = requests }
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
        rw_airplay_stop()
        if sharingVideo { UIApplication.shared.isIdleTimerDisabled = false }
        sharingVideo = false
        hasPlayback = false
        externalVideoActive = false
        receiverRequests = 0
    }

    private func localRelayURL(for id: String) -> URL? {
        guard let wifi = WiFiAddress.current() else {
            message = "AirPlay video needs a trusted Wi-Fi network with a private IPv4 address. Connect to Wi-Fi and try again."
            return nil
        }
        // Unpredictable, fresh capability for each playback session.
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let port = wifi.ip.withCString { ip in
            wifi.mask.withCString { mask in
                id.withCString { stream in
                    secret.withCString { token in rw_airplay_start(ip, mask, stream, token) }
                }
            }
        }
        guard port > 0, let url = URL(string: "http://\(wifi.ip):\(port)/relay/\(secret)/index.m3u8") else {
            rw_airplay_stop()
            message = "Could not start the AirPlay video relay. Check Wi-Fi and allow RelayWave Lab under Settings → Privacy & Security → Local Network."
            return nil
        }
        sharingVideo = true
        // This engine must stay in the foreground as it is serving the TV.
        UIApplication.shared.isIdleTimerDisabled = true
        return url
    }

    func play() {
        guard engineState == 2 else { return }
        var id = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.lowercased().hasPrefix("acestream://") { id = String(id.dropFirst("acestream://".count)) }
        guard id.utf8.count == 40, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { message = "Enter a 40-character hexadecimal Ace Stream ID."; return }
        id = id.lowercased()
        stopPlayback()
        do {
            // The playback category supports AirPlay audio/video; moviePlayback
            // declares the content type instead of using an audio-only session mode.
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            message = "Could not configure the media audio session: \(error.localizedDescription)"
            return
        }
        let url: URL?
        if airPlayVideo {
            url = localRelayURL(for: id)
        } else {
            url = URL(string: "http://127.0.0.1:6878/streams/ace/\(id).m3u8")
        }
        guard let url else { return }
        message = "Finding peers and buffering. This may take a minute or longer."
        let item = AVPlayerItem(url: url)
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self, self.player.currentItem === observed else { return }
                if observed.status == .readyToPlay {
                    self.message = self.sharingVideo
                        ? "Stream ready. Tap AirPlay in the video controls and select your TV."
                        : "Stream ready."
                }
                if observed.status == .failed {
                    let failure = observed.error?.localizedDescription ?? "The stream could not be played."
                    self.stopPlayback()
                    self.message = failure
                }
            }
        }
        hasPlayback = true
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
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(isOn: $model.airPlayVideo) {
                            Label("AirPlay video mode", systemImage: "airplayvideo")
                                .font(.subheadline.weight(.semibold))
                        }
                        .disabled(model.hasPlayback)
                        Text(model.hasPlayback
                            ? "Stop playback before changing this mode."
                            : "Enable on your trusted home Wi-Fi before pressing Play.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    NativeVideoPlayer(player: model.player)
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
                    if model.sharingVideo {
                        VStack(alignment: .leading, spacing: 5) {
                            Label(model.externalVideoActive ? "External video active" : "External video not active",
                                systemImage: model.externalVideoActive ? "checkmark.circle.fill" : "airplayvideo")
                                .foregroundStyle(model.externalVideoActive ? Color.green : Color.secondary)
                            Text("Wi-Fi receiver requests: \(model.receiverRequests)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                    Text(model.message).font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Keep RelayWave Lab open during video AirPlay. The video link is temporary and limited to the selected stream on your private Wi-Fi.")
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

// Use the native AVKit video controller so the user can choose the video AirPlay
// route in the player's own controls instead of the Control Center audio route.
struct NativeVideoPlayer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = false
        controller.videoGravity = .resizeAspect
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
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
