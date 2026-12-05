public import Foundation
import Platform

/// Feeds for apps that name none themselves, from `data/update-feeds.yaml`, by bundle id.
public enum UpdateFeeds {
    public static let builtIn: [String: URL] = DataFiles.locate("update-feeds.yaml").flatMap { try? load($0) } ?? [:]

    public static func load(_ url: URL) throws -> [String: URL] {
        guard let root = try SafeYAML.load(yaml: String(contentsOf: url, encoding: .utf8)) as? [String: Any], root["version"] as? Int == 1,
            let feeds = root["feeds"] as? [String: String]
        else { throw LocationsError(description: "update-feeds.yaml needs version 1 and feeds") }
        return try feeds.mapValues { text in
            guard let url = URL(string: text), url.scheme == "https" else {
                throw LocationsError(description: "update-feeds.yaml: \(text) is not an https address")
            }
            return url
        }
    }
}
