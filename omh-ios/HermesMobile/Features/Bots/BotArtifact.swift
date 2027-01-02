import Foundation

struct BotArtifactContext: Hashable {
    let connectionID: UUID
    let profile: String
    let sessionID: String
    let generation: Int
}

enum BotArtifactFailure: Error, LocalizedError {
    case unavailable, tooLarge, invalidReference, folder

    var errorDescription: String? {
        switch self {
        case .unavailable, .folder: return String(localized: "This file could not be opened. It may be missing or unavailable on this Hermes connection.")
        case .tooLarge: return String(localized: "This file is too large to preview on this device (25 MB maximum).")
        case .invalidReference: return String(localized: "This reference does not name a file on this Bot connection.")
        }
    }
}

enum BotArtifactReference {
    static func path(_ raw: String, address: URL) throws -> String {
        var path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !HostPath.isDrive(path), let url = URL(string: path), let scheme = url.scheme {
            if let file = HostPath.filePath(url) { return file }
            guard ["https", "http"].contains(scheme.lowercased()),
                  url.scheme == address.scheme, url.host == address.host, url.port == address.port,
                  url.path.hasPrefix(address.path),
                  ["/api/fs/download", "/api/files/download", "/api/media", "/api/fs/read-data-url"]
                      .contains(String(url.path.dropFirst(address.path.count))),
                  let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let query = parts.queryItems?.first(where: { $0.name == "path" })?.value,
                  HostPath.isDrive(query) || URL(string: query)?.scheme == nil else {
                throw BotArtifactFailure.invalidReference
            }
            path = query
        }
        guard HostPath.isLocal(path) else { throw BotArtifactFailure.invalidReference }
        return path
    }
}
