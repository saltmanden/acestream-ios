import AVFoundation
import Combine
import SwiftUI

enum PlaybackState: Equatable {
    case idle, connecting, buffering, playing, paused, ended, failed(String)

    var label: String {
        switch self {
        case .idle: return "Ready"
        case .connecting: return "Connecting"
        case .buffering: return "Buffering"
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .ended: return "Ended"
        case .failed: return "Playback failed"
        }
    }
}

@MainActor
final class PlayerModel: ObservableObject {
    @Published var input = ""
    @Published var title = ""
    @Published var format: MediaFormat = .automatic
    @Published var directIsLive = true
    @Published var engineAddress: String
    @Published var active: PlayableStream?
    @Published private(set) var state: PlaybackState = .idle
    @Published var message: String?
    @Published private(set) var history: [SavedStream]
    @Published private(set) var favorites: [SavedStream]
    @Published var rememberHistory: Bool {
        didSet {
            defaults.set(rememberHistory, forKey: "rememberHistory")
            if !rememberHistory { clearHistory() }
        }
    }

    let player = AVPlayer()
    private let defaults: UserDefaults
    private var itemObservation: NSKeyValueObservation?
    private var timeObservation: NSKeyValueObservation?
    private var notifications: [NSObjectProtocol] = []
    private var timeoutTask: Task<Void, Never>?
    private var generation = UUID()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        engineAddress = defaults.string(forKey: "engineAddress") ?? ""
        history = Self.read("history", from: defaults)
        favorites = Self.read("favorites", from: defaults)
        rememberHistory = defaults.object(forKey: "rememberHistory") as? Bool ?? true
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
    }

    var currentInputIsAce: Bool {
        if case .some(.ace(_)) = try? StreamLink.parse(input) { return true }
        return input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("acestream://")
    }

    func resolvedInput() throws -> PlayableStream {
        try StreamLink.parse(input).resolve(engineAddress: engineAddress, format: format,
                                            directIsLive: directIsLive, title: title)
    }

    func saveEngine(_ address: String) throws {
        let cleaned = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleaned.isEmpty { _ = try StreamLink.validateEngine(cleaned) }
        engineAddress = cleaned
        defaults.set(cleaned, forKey: "engineAddress")
    }

    func playInput() {
        do { play(try resolvedInput()) }
        catch { message = error.localizedDescription }
    }

    func play(_ stream: PlayableStream) {
        stopLocal()
        active = stream
        state = .connecting
        message = nil
        addToHistory(stream)

        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { /* Playback may still succeed, so do not abort. */ }

        let item = AVPlayerItem(url: stream.url)
        item.preferredForwardBufferDuration = stream.isLive ? 8 : 0
        let token = generation
        player.replaceCurrentItem(with: item)
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if observed.status == .failed {
                    self.fail("The video could not be opened. Check the URL, available peers, engine and supported codecs.")
                } else if observed.status == .readyToPlay && self.state == .connecting {
                    self.refreshState()
                }
            }
        }

        timeObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                self.refreshState()
            }
        }

        let center = NotificationCenter.default
        notifications = [
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.state = .ended
                }
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.generation == token else { return }
                    self.fail("The stream was interrupted. Try opening it again.")
                }
            }
        ]

        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 35_000_000_000)
            guard !Task.isCancelled, let self, self.generation == token else { return }
            if self.state == .connecting || self.state == .buffering {
                self.message = "This stream is taking a while to start. Check the engine, peers and Wi-Fi, or retry."
            }
        }
        player.play()
    }

    func stopLocal() {
        generation = UUID()
        timeoutTask?.cancel()
        timeoutTask = nil
        itemObservation?.invalidate()
        timeObservation?.invalidate()
        itemObservation = nil
        timeObservation = nil
        notifications.forEach { NotificationCenter.default.removeObserver($0) }
        notifications.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        active = nil
        state = .idle
    }

    func retry() {
        if let active { play(active) } else { playInput() }
    }

    func select(_ saved: SavedStream) {
        input = saved.input
        title = saved.title
        format = saved.format
        directIsLive = saved.isLive
    }

    func isFavorite(_ stream: PlayableStream) -> Bool {
        favorites.contains { $0.id == stream.input }
    }

    func toggleFavorite(_ stream: PlayableStream) {
        if isFavorite(stream) { favorites.removeAll { $0.id == stream.input } }
        else { favorites.insert(SavedStream(stream), at: 0) }
        save(favorites, key: "favorites")
    }

    func removeFavorite(_ id: String) {
        favorites.removeAll { $0.id == id }
        save(favorites, key: "favorites")
    }

    func addToHistory(_ stream: PlayableStream) {
        guard rememberHistory else { return }
        history.removeAll { $0.id == stream.input }
        history.insert(SavedStream(stream), at: 0)
        history = Array(history.prefix(20))
        save(history, key: "history")
    }

    func clearHistory() {
        history = []
        save(history, key: "history")
    }

    private func refreshState() {
        guard active != nil, state != .ended else { return }
        if case .failed = state { return }
        switch player.timeControlStatus {
        case .playing:
            state = .playing
            timeoutTask?.cancel()
            if message?.hasPrefix("This stream is taking") == true { message = nil }
        case .waitingToPlayAtSpecifiedRate: state = .buffering
        case .paused:
            if player.currentItem?.status == .readyToPlay { state = .paused }
        @unknown default: state = .buffering
        }
    }

    private func fail(_ detail: String) {
        player.pause()
        state = .failed(detail)
        message = detail
        timeoutTask?.cancel()
    }

    private static func read(_ key: String, from defaults: UserDefaults) -> [SavedStream] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SavedStream].self, from: data)) ?? []
    }

    private func save(_ items: [SavedStream], key: String) {
        defaults.set(try? JSONEncoder().encode(items), forKey: key)
    }
}
