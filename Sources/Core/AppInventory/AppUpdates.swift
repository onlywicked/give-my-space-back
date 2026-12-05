public import Foundation

/// A newer version of an installed app.
public struct AppUpdate: Identifiable, Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// Homebrew installed it and updates it, by cask token.
        case homebrew(String)
        /// It has its own updater (Sparkle or Electron's); opening it lets that updater install the new version.
        case updatesItself
        /// From the App Store, updated there: its page.
        case appStore(URL)
    }

    public var id: String { app.path }
    public let app: URL
    public let name: String
    public let installed: String
    public let latest: String
    public let source: Source
}

/// Compares version strings the way people read them: by number, part by part.
public enum AppVersion {
    static func parts(_ version: String) -> [Int] {
        let base = version.split(separator: ",").first.map(String.init) ?? version
        let numbers = base.split { !$0.isNumber }.compactMap { Int($0) }
        var trimmed = numbers
        while trimmed.last == 0 { trimmed.removeLast() }
        return trimmed
    }

    /// Whether `version` is later than `other`. A version with letters only, like "latest", is never newer.
    public static func isNewer(_ version: String, than other: String) -> Bool {
        let a = parts(version)
        let b = parts(other)
        guard !a.isEmpty else { return false }
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }
}

/// Finds updates for installed apps from Homebrew and from each app's own update feed. Feeds are read only when asked.
public struct AppUpdates: Sendable {
    public typealias Fetch = @Sendable (URL) async -> Data?
    let applicationFolders: [URL]
    let locate: @Sendable (String) -> String?
    let run: CommandLineTools.Runner
    let fetch: Fetch
    /// Feeds for apps that name none themselves, by bundle id.
    let knownFeeds: [String: URL]
    /// Microsoft AutoUpdate's `msupdate`, when it is installed.
    let autoUpdate: String?

    public init(
        applicationFolders: [URL],
        locate: @escaping @Sendable (String) -> String?,
        run: @escaping CommandLineTools.Runner,
        fetch: @escaping Fetch,
        knownFeeds: [String: URL] = [:],
        autoUpdate: String? = nil
    ) {
        self.knownFeeds = knownFeeds
        self.autoUpdate = autoUpdate
        self.applicationFolders = applicationFolders
        self.locate = locate
        self.run = run
        self.fetch = fetch
    }

    public static func standard() -> Self {
        let tools = CommandLineTools.standard()
        let home = FileManager.default.homeDirectoryForCurrentUser
        return Self(
            applicationFolders: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")], locate: tools.locate,
            run: tools.run,
            fetch: { url in
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.setValue("GiveMySpaceBack", forHTTPHeaderField: "User-Agent")
                guard url.scheme == "https", let (data, response) = try? await URLSession.shared.data(for: request),
                    (response as? HTTPURLResponse)?.statusCode == 200
                else { return nil }
                return data
            },
            knownFeeds: UpdateFeeds.builtIn, autoUpdate: MicrosoftAutoUpdate.installedTool())
    }

    /// Every update, each app from one source: Homebrew's, then the App Store's, then Electron's feed, then Sparkle's.
    public func list() async -> [AppUpdate] {
        let casks = homebrewApps()
        var handled = Set(casks.map(\.app.standardizedFileURL.path))
        let store = await appStore(skipping: handled)
        handled.formUnion(
            applicationFolders.flatMap(AppInventory.appBundles).filter {
                FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/_MASReceipt/receipt").path)
            }.map(\.standardizedFileURL.path))
        let electron = await electron(skipping: handled)
        let sparkle = await sparkle(skipping: Array(handled.map { URL(fileURLWithPath: $0) }) + electron.map(\.app))
        return (updates(from: casks) + store + electron + sparkle).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    struct Cask {
        let token: String
        let app: URL
        let latest: String
    }

    /// Apps Homebrew installed, found on disk by the app its cask names.
    func homebrewApps() -> [Cask] {
        guard let brew = locate("brew"), let info = run([brew, "info", "--cask", "--json=v2", "--installed"]), info.status == 0,
            let root = try? JSONSerialization.jsonObject(with: Data(info.output.utf8)) as? [String: Any],
            let casks = root["casks"] as? [[String: Any]]
        else { return [] }
        return casks.compactMap { cask -> Cask? in
            guard let token = cask["token"] as? String, let latest = cask["version"] as? String else { return nil }
            let names = (cask["artifacts"] as? [[String: Any]] ?? []).flatMap { ($0["app"] as? [Any] ?? []).compactMap { $0 as? String } }
            let app = names.lazy.flatMap { name in applicationFolders.map { $0.appendingPathComponent(name) } }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            return app.map { Cask(token: token, app: $0, latest: latest) }
        }
    }

    func homebrew() -> [AppUpdate] { updates(from: homebrewApps()) }

    /// The copy on disk decides, not Homebrew's record: an app that updated itself is up to date.
    private func updates(from casks: [Cask]) -> [AppUpdate] {
        casks.compactMap { cask in
            guard let installed = Self.version(of: cask.app), AppVersion.isNewer(cask.latest, than: installed) else { return nil }
            let latest = cask.latest.split(separator: ",").first.map(String.init) ?? cask.latest
            return AppUpdate(
                app: cask.app, name: cask.app.deletingPathExtension().lastPathComponent, installed: installed, latest: latest,
                source: .homebrew(cask.token))
        }
    }

    /// Apps with a Sparkle feed, each feed read once, at the same time.
    public func sparkle(skipping skipped: [URL]) async -> [AppUpdate] {
        let skip = Set(skipped.map(\.standardizedFileURL.path))
        let apps = applicationFolders.flatMap(AppInventory.appBundles).filter { !skip.contains($0.standardizedFileURL.path) }
        return await withTaskGroup(of: AppUpdate?.self) { group in
            for app in apps {
                guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
                    let feed = (info["SUFeedURL"] as? String).flatMap(URL.init(string:))
                        ?? (info["CFBundleIdentifier"] as? String).flatMap({ knownFeeds[$0] }).flatMap({
                            $0.pathExtension == "yml" ? nil : $0
                        }),
                    let installed = info["CFBundleShortVersionString"] as? String
                else { continue }
                let build = info["CFBundleVersion"] as? String ?? ""
                group.addTask {
                    guard let data = await fetch(feed), let newest = Appcast.newest(in: data, installed: installed, build: build) else {
                        return nil
                    }
                    return AppUpdate(
                        app: app, name: app.deletingPathExtension().lastPathComponent, installed: installed, latest: newest,
                        source: .updatesItself)
                }
            }
            var found: [AppUpdate] = []
            for await update in group { if let update { found.append(update) } }
            return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    static func version(of app: URL) -> String? {
        (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any])?["CFBundleShortVersionString"]
            as? String
    }

    /// Runs `brew upgrade --cask`, or Microsoft AutoUpdate for a Microsoft app it knows, never while the app runs. Returns
    /// why it failed, or nil.
    public func upgrade(_ update: AppUpdate, running: Set<String>) -> String? {
        guard case .homebrew(let token) = update.source, let brew = locate("brew") else { return "Homebrew is not installed" }
        let id =
            (NSDictionary(contentsOf: update.app.appendingPathComponent("Contents/Info.plist")) as? [String: Any])?["CFBundleIdentifier"]
            as? String
        if let id, running.contains(id) { return "Quit \(update.name) first" }
        switch upgradeThroughAutoUpdate(update) {
        case .installed: return nil
        case .failed(let problem): return problem
        case .notKnown: break
        }
        guard let result = run([brew, "upgrade", "--cask", token]), result.status == 0 else {
            return "Homebrew could not update \(update.name)"
        }
        return nil
    }
}

/// Reads a Sparkle appcast: the newest version in it, beta and other channels left out.
final class Appcast: NSObject, XMLParserDelegate {
    private var items: [(short: String?, build: String?)] = []
    private var current: (short: String?, build: String?, channel: Bool)?
    private var text = ""

    static func newest(in data: Data, installed: String, build: String) -> String? {
        let reader = Appcast()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { return nil }
        var best: String?
        for item in reader.items {
            if let short = item.short {
                if AppVersion.isNewer(short, than: installed), best.map({ AppVersion.isNewer(short, than: $0) }) ?? true { best = short }
            } else if let number = item.build, AppVersion.isNewer(number, than: build), best == nil {
                best = number
            }
        }
        return best
    }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]
    ) {
        text = ""
        if name == "item" { current = (nil, nil, false) }
        if name == "enclosure", var item = current {
            item.short = item.short ?? attributes["sparkle:shortVersionString"]
            item.build = item.build ?? attributes["sparkle:version"]
            current = item
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "sparkle:shortVersionString": current?.short = value
        case "sparkle:version": current?.build = value
        case "sparkle:channel": current?.channel = true
        case "item":
            if let item = current, !item.channel { items.append((item.short, item.build)) }
            current = nil
        default: break
        }
    }
}
