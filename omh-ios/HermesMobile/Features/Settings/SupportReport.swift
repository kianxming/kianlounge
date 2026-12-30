import UIKit

struct SupportReport {
    enum Channel: String {
        case debug = "Debug", branch = "Branch", release = "Release"
    }

    var appVersion: String?
    var build: String?
    var channel: Channel
    var iOSVersion: String
    var device: String
    var serverKind: ServerKind?
    var serverRelease: String?
    var lastAttempt: HermesAttemptRecord? = nil

    var text: String {
        var lines = [
            "OMH support details",
            "App version: \(appVersion ?? "unknown") (\(build ?? "unknown"))",
            "Channel: \(channel.rawValue)",
            "iOS: \(iOSVersion)",
            "Device: \(device)",
            "Server kind: \(serverKindName ?? "unknown")",
            "Server release: \(serverRelease ?? "unknown")",
        ]
        if serverKind == .hermes {
            lines.append("Tested Hermes release: \(HermesCompatibility.testedVersion)")
        }
        if let lastAttempt {
            lines.append("Last connection attempt: \(lastAttempt.startedText)")
            lines += HermesAttemptRecord.Stage.allCases.map {
                "Attempt \($0.reportName.lowercased()): \(lastAttempt[$0].reportText)"
            }
        }
        return lines.joined(separator: "\n")
    }

    private var serverKindName: String? {
        switch serverKind {
        case .hermes: "Hermes"
        case .webui: "webui"
        case nil: nil
        }
    }
}

extension SupportReport {
    @MainActor init(server: ServerAccount?, connections: HermesConnections = .shared) {
        let info = Bundle.main.infoDictionary
        let channel: Channel
        #if DEBUG
        channel = .debug
        #else
        channel = Bundle.main.bundleIdentifier?.hasSuffix(".branch") == true ? .branch : .release
        #endif
        self.init(
            appVersion: info?["CFBundleShortVersionString"] as? String,
            build: info?["CFBundleVersion"] as? String,
            channel: channel,
            iOSVersion: UIDevice.current.systemVersion,
            device: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone",
            serverKind: server?.kind,
            serverRelease: server?.serverVersion,
            lastAttempt: server.flatMap { URL(string: $0.id) }.flatMap { connections.lastAttempt(server: $0) }
        )
    }
}
