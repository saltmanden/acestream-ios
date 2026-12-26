import Foundation

enum MediaFormat: String, CaseIterable, Codable, Identifiable, Hashable {
    case automatic = "Auto"
    case hls = "HLS"
    case mp4 = "MP4"

    var id: String { rawValue }
    var mimeType: String {
        switch self {
        case .mp4: return "video/mp4"
        case .automatic, .hls: return "application/vnd.apple.mpegurl"
        }
    }
}

enum StreamLink: Equatable {
    case ace(String)
    case direct(URL)

    enum Problem: LocalizedError, Equatable {
        case empty, invalidAceID, invalidURL, engineRequired, invalidEngine

        var errorDescription: String? {
            switch self {
            case .empty: return "Paste an Ace Stream ID, Ace Stream link or video URL."
            case .invalidAceID: return "An Ace Stream ID must contain exactly 40 hexadecimal characters."
            case .invalidURL: return "Enter a valid http:// or https:// video URL (HLS or MP4)."
            case .engineRequired: return "Ace Stream IDs need an external Ace Stream engine. Set its address in Settings, or use a direct video URL."
            case .invalidEngine: return "Enter an HTTP(S) engine address, such as http://192.168.1.50:6878, without a path, query or login."
            }
        }
    }

    static func parse(_ raw: String) throws -> StreamLink {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw Problem.empty }

        if input.lowercased().hasPrefix("acestream://") {
            let id = String(input.dropFirst("acestream://".count))
            guard isAceID(id) else { throw Problem.invalidAceID }
            return .ace(id.lowercased())
        }
        if isAceID(input) { return .ace(input.lowercased()) }

        guard let components = URLComponents(string: input),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else {
            if !input.contains("://") { throw Problem.invalidAceID }
            throw Problem.invalidURL
        }
        return .direct(url)
    }

    static func isAceID(_ text: String) -> Bool {
        text.utf8.count == 40 && text.utf8.allSatisfy {
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }
    }

    static func validateEngine(_ raw: String) throws -> URLComponents {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { throw Problem.engineRequired }
        guard let parts = URLComponents(string: input),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              parts.url != nil else { throw Problem.invalidEngine }
        return parts
    }

    var canonicalInput: String {
        switch self {
        case .ace(let id): return "acestream://\(id)"
        case .direct(let url): return url.absoluteString
        }
    }

    func resolve(engineAddress: String, format: MediaFormat, directIsLive: Bool, title: String = "") throws -> PlayableStream {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .ace(let id):
            var parts = try Self.validateEngine(engineAddress)
            parts.path = "/ace/manifest.m3u8"
            parts.queryItems = [URLQueryItem(name: "content_id", value: id)]
            guard let url = parts.url else { throw Problem.invalidEngine }
            return PlayableStream(
                input: canonicalInput, url: url,
                title: cleanTitle.isEmpty ? "Ace Stream · \(id.prefix(8).uppercased())" : cleanTitle,
                format: .hls, isLive: true, isAce: true
            )
        case .direct(let url):
            let chosen = format == .automatic
                ? (url.pathExtension.lowercased() == "mp4" ? MediaFormat.mp4 : MediaFormat.hls)
                : format
            return PlayableStream(
                input: canonicalInput, url: url,
                title: cleanTitle.isEmpty ? (url.host ?? "Direct stream") : cleanTitle,
                format: chosen, isLive: chosen == .hls && directIsLive, isAce: false
            )
        }
    }
}

struct PlayableStream: Equatable {
    let input: String
    let url: URL
    let title: String
    let format: MediaFormat
    let isLive: Bool
    let isAce: Bool

    var canChromecast: Bool {
        guard let host = url.host?.lowercased() else { return false }
        let plainHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        // A loopback link resolves to the receiver itself, not the iPhone.
        return plainHost != "localhost" && plainHost != "::1" &&
               plainHost != "0.0.0.0" && !plainHost.hasPrefix("127.")
    }
}

struct SavedStream: Codable, Equatable, Identifiable {
    var id: String { input }
    let input: String
    let title: String
    let format: MediaFormat
    let isLive: Bool
    let date: Date

    init(_ stream: PlayableStream, date: Date = Date()) {
        self.input = stream.input
        self.title = stream.title
        self.format = stream.format
        self.isLive = stream.isLive
        self.date = date
    }

    var detail: String {
        switch try? StreamLink.parse(input) {
        case .some(.ace(_)): return "Ace Stream"
        case .some(.direct(let url)): return "\(format.rawValue) • \(url.host ?? "Video")"
        case nil: return "Saved stream"
        }
    }
}
