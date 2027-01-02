import Foundation

struct FileReference: Hashable, Identifiable {
    let path: String
    let line: Int?
    let column: Int?

    var id: String { label }

    var name: String {
        HostPath.name(path)
    }

    var label: String {
        guard let line else { return name }
        guard let column else { return "\(name):\(line)" }
        return "\(name):\(line):\(column)"
    }

    static func resolvedLocalFile(_ raw: String, workspaceRoot: String) -> (absolute: String, display: String)? {
        let path: String
        if !HostPath.isDrive(raw), let url = URL(string: raw), let scheme = url.scheme {
            guard scheme.count > 1 else { return nil }
            guard let resolved = localLinkPath(url, workspaceRoot: workspaceRoot) else { return nil }
            path = resolved
        } else {
            path = raw
        }
        guard let end = path.unicodeScalars.last, !end.properties.isWhitespace, !(0x1C...0x1F).contains(end.value),
              !path.hasSuffix("/"), !path.contains("://"),
              let root = workspace(workspaceRoot),
              let file = HostPath.Absolute(path, relativeTo: root),
              file.drive.isEmpty || !path.hasSuffix("\\"),
              let name = file.parts.last else { return nil }
        let last = HostPath.name(file.drive.isEmpty ? path : HostPath.windowsPath(path))
        guard last != ".", last != ".." else { return nil }
        let relative = file.relative(to: root)
        guard relative != "" else { return nil }
        return (file.path, root.isRoot ? name : relative ?? name)
    }

    private static func workspace(_ root: String?) -> HostPath.Absolute? {
        HostPath.Absolute((root ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func localLinkPath(_ url: URL, workspaceRoot: String) -> String? {
        guard url.host?.isEmpty != false || url.isFileURL && url.host == "localhost",
              !url.hasDirectoryPath, !url.path().isEmpty else { return nil }
        return parse(url.absoluteString, workspaceRoot: workspaceRoot)?.path
            ?? absoluteMediaPath(url.absoluteString, workspaceRoot: workspaceRoot, resolvesBarePaths: true)
    }

    static func absoluteMediaPath(_ destination: String, workspaceRoot: String?, resolvesBarePaths: Bool = false) -> String? {
        let root = workspace(workspaceRoot)
        guard let normalized = HostPath.documentPath(destination, root: root) else { return nil }
        let bare = resolvesBarePaths && !normalized.contains(":") && !normalized.hasPrefix("#")
        guard let target = fileTarget(of: normalized) ?? (bare ? fileTarget(of: "./" + normalized) : nil) else { return nil }

        guard root?.path != "/" || HostPath.isAbsolute(target.path),
              let file = HostPath.Absolute(target.path, relativeTo: root), !file.parts.isEmpty else { return nil }
        return file.path
    }

    static func parse(_ destination: String, workspaceRoot: String?) -> FileReference? {
        guard let root = workspace(workspaceRoot), !root.isRoot else { return nil }

        guard let normalized = HostPath.documentPath(destination, root: root),
              let target = fileTarget(of: normalized) ?? relativeDocument(normalized) else { return nil }

        let position = splitPosition(path: target.path, fragment: target.fragment)
        guard let absolute = HostPath.Absolute(position.path, relativeTo: root),
              let relative = absolute.relative(to: root), !relative.isEmpty else { return nil }

        return FileReference(
            path: relative,
            line: position.line,
            column: position.column
        )
    }

    private struct Target {
        let path: String
        let fragment: String
    }

    private static func relativeDocument(_ destination: String) -> Target? {
        guard !destination.hasPrefix("#"), !destination.hasPrefix("?"),
              let target = fileTarget(of: "./" + destination) else { return nil }
        let path = target.path.dropFirst(2)
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count > 1, let first = components.first, !first.contains("."),
              let name = components.last, name.contains("."), !name.hasPrefix("."),
              !path.contains(":"), !path.contains("\\"), !path.contains("\0"),
              !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return nil }
        return target
    }

    private static func fileTarget(of destination: String) -> Target? {
        if destination.lowercased().hasPrefix("sandbox:/") {
            return fileTarget(of: String(destination.dropFirst("sandbox:".count)))
        }
        if destination.lowercased().hasPrefix("file:") {
            guard let url = URL(string: destination), let path = HostPath.filePath(url) else { return nil }
            return Target(path: path, fragment: url.fragment(percentEncoded: false) ?? "")
        }

        let acceptedPrefixes = ["/", "./", "../", "~/"]
        guard acceptedPrefixes.contains(where: destination.hasPrefix) || HostPath.isDrive(destination) else { return nil }

        var path = destination
        var fragment = ""
        if let hashIndex = path.firstIndex(of: "#") {
            fragment = String(path[path.index(after: hashIndex)...])
            path = String(path[..<hashIndex])
        }
        if let queryIndex = path.firstIndex(of: "?") {
            path = String(path[..<queryIndex])
        }
        return Target(
            path: path.removingPercentEncoding ?? path,
            fragment: fragment.removingPercentEncoding ?? fragment
        )
    }

    private struct Position {
        let path: String
        let line: Int?
        let column: Int?
    }

    private static func splitPosition(path: String, fragment: String) -> Position {
        if let match = path.firstMatch(of: /:(\d+)(?::(\d+))?$/) {
            return Position(
                path: String(path[..<match.range.lowerBound]),
                line: positiveInt(match.1),
                column: match.2.flatMap(positiveInt)
            )
        }
        if let match = fragment.firstMatch(of: /^L(\d+)(?:C(\d+))?$/.ignoresCase()) {
            return Position(path: path, line: positiveInt(match.1), column: match.2.flatMap(positiveInt))
        }
        return Position(path: path, line: nil, column: nil)
    }

    private static func positiveInt(_ digits: Substring) -> Int? {
        guard let value = Int(digits), value > 0 else { return nil }
        return value
    }
}

enum HostPath {
    static func isDrive(_ path: some StringProtocol) -> Bool {
        guard let first = path.first, first.isASCII, first.isLetter else { return false }
        let rest = path.dropFirst()
        return (rest.hasPrefix(":/") || rest.hasPrefix(":\\")) && !rest.hasPrefix("://")
    }

    static func isLocal(_ path: some StringProtocol, windows: Bool = false) -> Bool {
        let bytes = path.utf8
        guard let first = bytes.first, !bytes.contains(0) else { return false }
        let slash = UInt8(ascii: "/"), backslash = UInt8(ascii: "\\")
        if windows && first == backslash { return false }
        guard first == slash || first == backslash, let second = bytes.dropFirst().first else { return true }
        return second != slash && second != backslash
    }

    static func isAbsolute(_ path: some StringProtocol) -> Bool {
        (isDrive(path) || path.hasPrefix("/")) && isLocal(path)
    }

    static func isAnchored(_ path: some StringProtocol) -> Bool {
        isAbsolute(path) || path.hasPrefix("~/")
    }

    static func windowsPath(_ path: String) -> String {
        path.replacingOccurrences(of: "\\", with: "/")
    }

    static func identity(_ path: String) -> String {
        isDrive(path) ? windowsPath(path).lowercased() : path
    }

    static func name(_ path: String) -> String {
        let windows = isDrive(path)
        return path.split(whereSeparator: { $0 == "/" || (windows && $0 == "\\") }).last.map(String.init) ?? ""
    }

    static func documentPath(_ destination: String, root: Absolute?) -> String? {
        var value = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("<"), value.hasSuffix(">") { value = String(value.dropFirst().dropLast()) }
        guard !value.lowercased().hasPrefix("file:") else { return value }
        let path = value.replacingOccurrences(of: "%5C", with: "\\", options: .caseInsensitive)
        let windows = root?.drive.isEmpty == false
        guard isLocal(path, windows: windows) else { return nil }
        guard isDrive(path) || (windows && !path.hasPrefix("/")) else { return value }
        return windowsPath(path)
    }

    static func lastSeparator(in path: String) -> String.Index? {
        let windows = isDrive(path)
        return path.lastIndex { $0 == "/" || (windows && $0 == "\\") }
    }

    static func folderPrefix(_ path: String) -> String {
        guard let slash = lastSeparator(in: path) else { return path + "/" }
        return path.index(after: slash) == path.endIndex ? path : path + String(path[slash])
    }

    static func parent(of path: String) -> String? {
        let trimmed = path.hasSuffix("/") || (isDrive(path) && path.hasSuffix("\\")) ? String(path.dropLast()) : path
        guard let slash = lastSeparator(in: trimmed) else { return nil }
        return String(trimmed[...slash])
    }

    static func filePath(_ url: URL) -> String? {
        guard url.isFileURL, url.host?.isEmpty != false || url.host == "localhost" else { return nil }
        let encoded = url.path().lowercased()
        let path = url.path(percentEncoded: false)
        guard path.hasPrefix("/"), isAbsolute(path),
              !encoded.contains("%2f"), !encoded.contains("%5c") else { return nil }
        return isDrive(path.dropFirst()) ? String(path.dropFirst()) : path
    }

    struct Absolute {
        let drive: String
        let parts: [String]

        var path: String { drive + "/" + parts.joined(separator: "/") }
        var isRoot: Bool { parts.isEmpty }

        init?(_ path: String, relativeTo root: Absolute? = nil) {
            guard HostPath.isLocal(path, windows: root?.drive.isEmpty == false) else { return nil }
            var tail = path[...]
            var components: [String] = []
            if HostPath.isDrive(path) {
                guard root?.drive.isEmpty != true else { return nil }
                drive = String(path.prefix(2))
                tail = path.dropFirst(2)
            } else if path.hasPrefix("/") {
                drive = ""
            } else {
                guard let root else { return nil }
                drive = root.drive
                components = root.parts
                if path.hasPrefix("~/") {
                    guard drive.isEmpty, components.count >= 2, ["Users", "home"].contains(components[0]) else { return nil }
                    components = Array(components.prefix(2))
                    tail = path.dropFirst(2)
                }
            }
            let windows = !drive.isEmpty
            for part in tail.split(whereSeparator: { $0 == "/" || (windows && $0 == "\\") }) {
                switch part {
                case ".": continue
                case "..":
                    guard components.popLast() != nil else { return nil }
                default:
                    if windows && (part.contains(":") || part.hasSuffix(".") || part.hasSuffix(" ")) { return nil }
                    components.append(String(part))
                }
            }
            parts = components
        }

        func relative(to root: Absolute) -> String? {
            guard drive.lowercased() == root.drive.lowercased(), parts.count >= root.parts.count else { return nil }
            for (part, base) in zip(parts, root.parts) {
                guard (drive.isEmpty ? part == base : part.lowercased() == base.lowercased()) else { return nil }
            }
            return parts.dropFirst(root.parts.count).joined(separator: "/")
        }
    }
}

struct WorkspaceFileMention: Equatable {
    let path: String

    init?(path: String) {
        guard !path.hasPrefix("/"), !path.hasPrefix("~"), !path.hasPrefix("@"),
              !path.contains(":"), !path.contains("\\"),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: {
                  $0.isEmpty || $0 == "." || $0 == ".."
              }),
              path.rangeOfCharacter(from: .controlCharacters) == nil,
              path.range(of: #"^(diff|staged)\b"#, options: .regularExpression) == nil,
              ComposerChipTokenizer.fileReferenceCandidates(in: "@\(path) ") == [path] else { return nil }
        self.path = path
    }

    func appending(to draft: String) -> String {
        let separator = draft.isEmpty || draft.last?.isWhitespace == true ? "" : " "
        return draft + separator + "@\(path) "
    }
}

enum BinaryFilePreview: Equatable {
    case quickLook
    case unavailable

    init?(path: String) {
        let pathExtension = URL(fileURLWithPath: HostPath.name(path)).pathExtension.lowercased()
        if Self.quickLookExtensions.contains(pathExtension) {
            self = .quickLook
        } else if Self.unavailableExtensions.contains(pathExtension) {
            self = .unavailable
        } else {
            return nil
        }
    }

    private static let quickLookExtensions: Set<String> = [
        "aiff", "avi", "doc", "docx", "flac", "key", "m4a", "mov", "mp3", "mp4", "numbers",
        "pages", "pdf", "ppt", "pptx", "rtf", "svg", "usdz", "wav", "xls", "xlsx"
    ]

    private static let unavailableExtensions: Set<String> = [
        "7z", "a", "bin", "bz2", "class", "db", "dmg", "dylib", "exe", "gz",
        "jar", "o", "pkg", "pyc", "rar", "sqlite", "tar", "tgz", "xz", "zip"
    ]
}
