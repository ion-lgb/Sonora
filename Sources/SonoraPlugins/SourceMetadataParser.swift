import Foundation
import SonoraCore

public enum SourceMetadataParser {
    public static func parseMetadata(from script: String, fallbackName: String = "自定义插件") -> PluginMetadata {
        var name = fallbackName
        var description = ""
        var version = "1.0.0"
        var author = ""
        var homepage = ""
        var sourceKey: String?

        let lines = script
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .prefix(80)

        let tags = ["name", "description", "version", "author", "homepage", "sourceKey"]
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            for tag in tags {
                let marker = "@\(tag)"
                if let range = line.range(of: marker) {
                    let after = String(line[range.upperBound...])
                        .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":")))
                        .replacingOccurrences(of: "*/", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    guard !after.isEmpty else { continue }
                    switch tag {
                    case "name": name = after
                    case "description": description = after
                    case "version": version = after
                    case "author": author = after
                    case "homepage": homepage = after
                    case "sourceKey": sourceKey = after
                    default: break
                    }
                }
            }
        }

        return PluginMetadata(
            name: name,
            description: description,
            version: version,
            author: author,
            homepage: homepage,
            sourceKey: sourceKey
        )
    }

    public static func detectKind(from script: String) -> PluginKind {
        if script.contains("sonoraPlugin") {
            return .sonoraCatalog
        }
        return .lxCustomSource
    }
}
