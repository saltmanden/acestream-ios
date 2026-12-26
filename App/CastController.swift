import Foundation
import Combine
import GoogleCast

final class CastController: NSObject, ObservableObject, GCKRequestDelegate, GCKSessionManagerListener {
    @Published private(set) var connected = false
    @Published private(set) var status = "Not connected"
    @Published private(set) var hasStream = false
    private var pendingRequest: GCKRequest?
    private var completion: (() -> Void)?

    private var manager: GCKSessionManager { GCKCastContext.sharedInstance().sessionManager }

    func begin() {
        manager.remove(self)
        manager.add(self)
        syncConnection()
    }

    func end() { manager.remove(self) }

    func send(_ stream: PlayableStream, onAccepted: @escaping () -> Void) {
        guard stream.canChromecast else {
            status = "Use an address reachable from the TV (not localhost)."
            return
        }
        guard let client = manager.currentCastSession?.remoteMediaClient else {
            status = "Tap the Cast icon and choose your TV first."
            return
        }
        // Avoid overlapping tracked requests if the button is tapped twice.
        guard pendingRequest == nil else { return }
        let metadata = GCKMediaMetadata(metadataType: .generic)
        metadata.setString(stream.title, forKey: kGCKMetadataKeyTitle)
        let info = GCKMediaInformationBuilder(contentURL: stream.url)
        info.streamType = stream.isLive ? .live : .buffered
        info.contentType = stream.format.mimeType
        info.metadata = metadata
        let load = GCKMediaLoadRequestDataBuilder()
        load.mediaInformation = info.build()
        let request = client.loadMedia(with: load.build())
        pendingRequest = request
        completion = onAccepted
        status = "Sending to Chromecast…"
        request.delegate = self
    }

    func stop() {
        guard let client = manager.currentCastSession?.remoteMediaClient else { return }
        client.stop()
        hasStream = false
        status = "Stop requested"
    }

    func syncConnection() {
        connected = manager.currentCastSession?.remoteMediaClient != nil
        if !connected {
            hasStream = false
            pendingRequest = nil
            completion = nil
        }
        status = connected ? "Connected · choose a stream to cast" : "Not connected"
    }

    func sessionManager(_ sessionManager: GCKSessionManager, didStart session: GCKSession) {
        DispatchQueue.main.async { [weak self] in self?.syncConnection() }
    }
    func sessionManager(_ sessionManager: GCKSessionManager, didResumeSession session: GCKSession) {
        DispatchQueue.main.async { [weak self] in self?.syncConnection() }
    }
    func sessionManager(_ sessionManager: GCKSessionManager, didEnd session: GCKSession, withError error: Error?) {
        DispatchQueue.main.async { [weak self] in self?.syncConnection() }
    }

    func requestDidComplete(_ request: GCKRequest) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingRequest === request else { return }
            self.pendingRequest = nil
            self.hasStream = true
            self.status = "Load accepted · check the TV"
            let callback = self.completion
            self.completion = nil
            callback?()
        }
    }

    func request(_ request: GCKRequest, didFailWithError error: GCKError) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingRequest === request else { return }
            self.pendingRequest = nil
            self.completion = nil
            self.status = "TV load failed. Check URL reachability, codecs and HLS CORS."
        }
    }

    func request(_ request: GCKRequest, didAbortWithReason reason: GCKRequestAbortReason) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pendingRequest === request else { return }
            self.pendingRequest = nil
            self.completion = nil
            self.status = "Cast request interrupted · try again"
        }
    }
}
