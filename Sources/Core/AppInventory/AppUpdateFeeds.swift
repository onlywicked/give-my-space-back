import Foundation

extension AppUpdates {
    /// Apps from the App Store, by their receipt: the App Store's own answer for each, its Mac version only, since an
    /// iPhone app can share the bundle id. The update opens in the App Store.
    func appStore(skipping skipped: Set<String>) async -> [AppUpdate] {
        let region = (Locale.current.region?.identifier ?? "US").lowercased()
        let apps = applicationFolders.flatMap(AppInventory.appBundles).filter {
            !skipped.contains($0.standardizedFileURL.path)
                && FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        }
        return await withTaskGroup(of: AppUpdate?.self) { group in
            for app in apps {
                guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
                    let id = info["CFBundleIdentifier"] as? String, let installed = info["CFBundleShortVersionString"] as? String,
                    var lookup = URLComponents(string: "https://itunes.apple.com/lookup")
                else { continue }
                lookup.queryItems = [
                    .init(name: "bundleId", value: id), .init(name: "country", value: region), .init(name: "entity", value: "macSoftware"),
                ]
                guard let url = lookup.url else { continue }
                group.addTask {
                    guard let data = await fetch(url),
                        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                        let result = (object["results"] as? [[String: Any]] ?? []).first(where: {
                            $0["kind"] as? String == "mac-software" && $0["bundleId"] as? String == id
                        }),
                        let latest = result["version"] as? String, AppVersion.isNewer(latest, than: installed),
                        let page = (result["trackViewUrl"] as? String).flatMap(URL.init(string:))
                    else { return nil }
                    return AppUpdate(
                        app: app, name: app.deletingPathExtension().lastPathComponent, installed: installed, latest: latest,
                        source: .appStore(page))
                }
            }
            return await group.reduce(into: []) { found, update in if let update { found.append(update) } }
        }
    }

    /// Electron apps, by the feed their updater reads (`Contents/Resources/app-update.yml`): its newest version. They
    /// install it themselves when opened.
    func electron(skipping skipped: Set<String>) async -> [AppUpdate] {
        let apps = applicationFolders.flatMap(AppInventory.appBundles).filter { !skipped.contains($0.standardizedFileURL.path) }
        return await withTaskGroup(of: AppUpdate?.self) { group in
            for app in apps {
                let known = Self.bundleID(of: app).flatMap { knownFeeds[$0] }.flatMap { $0.pathExtension == "yml" ? $0 : nil }
                let own = (try? String(contentsOf: app.appendingPathComponent("Contents/Resources/app-update.yml"), encoding: .utf8))
                    .flatMap { Self.electronFeed(Self.yamlPairs($0)) }
                guard let feed = own ?? known, let installed = Self.version(of: app) else { continue }
                group.addTask {
                    guard let data = await fetch(feed), let latest = Self.yamlPairs(String(decoding: data, as: UTF8.self))["version"],
                        AppVersion.isNewer(latest, than: installed)
                    else { return nil }
                    return AppUpdate(
                        app: app, name: app.deletingPathExtension().lastPathComponent, installed: installed, latest: latest,
                        source: .updatesItself)
                }
            }
            return await group.reduce(into: []) { found, update in if let update { found.append(update) } }
        }
    }

    /// Where an Electron updater looks: `latest-mac.yml` in a GitHub repository's latest release, at a plain address,
    /// or in an S3 bucket.
    static func electronFeed(_ settings: [String: String]) -> URL? {
        switch settings["provider"] {
        case "github":
            guard let owner = settings["owner"], let repo = settings["repo"] else { return nil }
            return URL(string: "https://github.com/\(owner)/\(repo)/releases/latest/download/latest-mac.yml")
        case "generic":
            guard let base = settings["url"], base.hasPrefix("https://") else { return nil }
            return URL(string: base.hasSuffix("/") ? base + "latest-mac.yml" : base + "/latest-mac.yml")
        case "s3":
            guard let bucket = settings["bucket"] else { return nil }
            let endpoint = settings["endpoint"] ?? "https://\(bucket).s3.amazonaws.com"
            let path = settings["path"].map { "/" + $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) } ?? ""
            let base = settings["endpoint"] == nil ? endpoint : endpoint + "/" + bucket
            return URL(string: base + path + "/latest-mac.yml")
        default: return nil
        }
    }

    static func bundleID(of app: URL) -> String? {
        (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any])?["CFBundleIdentifier"] as? String
    }

    /// The top-level `key: value` lines of a small YAML file, quotes taken off.
    static func yamlPairs(_ text: String) -> [String: String] {
        var pairs: [String: String] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix(" ") && !line.hasPrefix("-") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(
                in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "'\"")))
            if !value.isEmpty, pairs[key] == nil { pairs[key] = value }
        }
        return pairs
    }
}
