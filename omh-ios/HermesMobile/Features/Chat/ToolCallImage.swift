import SwiftUI

enum ToolCallImage {
    private static let resultImageKeys = ["image_path", "screenshot_path"]
    private static let resultLinkKeys = ["image_url", "url", "path", "image_path"]
    private static let argumentLinkKeys = ["image_url", "url", "path"]

    private static let shareableScreenshot = #/\(shareable screenshot saved to ([^\r\n]*?computer_use_[0-9a-f]{32}\.(?:png|jpe?g))\)/#
        .ignoresCase()

    static func reference(for toolCall: ToolCall, status: ToolCallLogRow.Status) -> TranscriptMediaReference? {
        guard status == .success else { return nil }

        let args = toolCall.args ?? [:]
        let parsed = toolCall.preview.flatMap(ToolCallDisplayFormatter.parsedJSONValue(from:))
        let result: [String: JSONValue] = if case .object(let object)? = parsed { object } else { [:] }
        let meta: [String: JSONValue] = if case .object(let object)? = result["meta"] { object } else { [:] }

        var candidates: [JSONValue?] = [toolCall.imagePath.map(JSONValue.string)]
        switch toolCall.name {
        case "vision_analyze": candidates.append(args["image_url"])
        case "image_generate": candidates += [result["image"], meta["image"]]
        default: break
        }
        if (toolCall.name ?? "").lowercased().replacingOccurrences(of: " ", with: "_") == "computer_use" {
            if let parsed {
                candidates.append(screenshot(in: parsed))
            } else if let text = toolCall.preview?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.hasPrefix("{"), !text.hasPrefix("[") {
                candidates.append(screenshot(in: .string(text)))
            }
        }
        candidates += resultImageKeys.flatMap { [result[$0], meta[$0]] }
        candidates += resultLinkKeys.map { result[$0] }
        candidates += argumentLinkKeys.map { args[$0] }
        return candidates.lazy.compactMap(image).first
    }

    private static func screenshot(in value: JSONValue) -> JSONValue? {
        switch value {
        case .string(let text):
            guard let match = text.firstMatch(of: shareableScreenshot) else { return nil }
            let path = String(match.1)
            guard HostPath.isAbsolute(path) else { return nil }
            return .string(path)
        case .array(let parts):
            for part in parts {
                if let path = screenshot(in: part) { return path }
            }
        case .object(let fields):
            for key in ["content", "text", "text_summary", "summary"] {
                if let field = fields[key], let path = screenshot(in: field) { return path }
            }
        default: break
        }
        return nil
    }

    private static func image(_ value: JSONValue?) -> TranscriptMediaReference? {
        guard case .string(let raw)? = value else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.lowercased().hasPrefix("data:") else { return nil }
        let reference = TranscriptMediaReference(rawReference: trimmed)
        guard reference.isRasterImageCandidate, !reference.isExtensionlessRemoteMediaCandidate else { return nil }
        return reference
    }
}

struct ToolCallImageContext: Equatable {
    let cacheNamespace: String
    let loadImage: TranscriptMediaImageLoader
    let preview: (TranscriptMediaReference) -> Void

    static func == (lhs: ToolCallImageContext, rhs: ToolCallImageContext) -> Bool {
        lhs.cacheNamespace == rhs.cacheNamespace
    }
}

extension EnvironmentValues {
    @Entry var toolCallImageContext: ToolCallImageContext? = nil
}
