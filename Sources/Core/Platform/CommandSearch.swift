public import Foundation

/// Where package managers install commands. The app cannot read the PATH a person's shell builds, so commands are looked
/// for in these folders instead.
public struct CommandSearch: Sendable {
    public static let systemFolders = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/opt/local/bin"]
    /// Under the home folder. A `*` part stands for any one folder, like each installed Node version.
    public static let homeFolders = [
        "~/.local/bin", "~/bin", "~/.bun/bin", "~/.cargo/bin", "~/.deno/bin", "~/.npm-global/bin", "~/.volta/bin", "~/.yarn/bin",
        "~/Library/pnpm", "~/.n/bin", "~/.asdf/shims", "~/.local/share/mise/shims", "~/.nvm/versions/node/*/bin",
        "~/.fnm/node-versions/*/installation/bin", "~/.local/share/mise/installs/node/*/bin", "~/.pyenv/shims",
        "~/.local/pipx/venvs/*/bin", "~/.opencode/bin", "~/.claude/local",
    ]

    public let home: URL
    /// False keeps the search inside the home folder, as rule fixtures need.
    public let outsideHome: Bool

    public init(home: URL, outsideHome: Bool = true) {
        self.home = home
        self.outsideHome = outsideHome
    }

    /// Every existing folder of the search, system folders first.
    public var folders: [String] {
        (outsideHome ? Self.systemFolders : []) + Self.homeFolders.flatMap(expand)
    }

    /// The first executable with this name in the search folders.
    public func locate(_ command: String) -> String? {
        folders.map { "\($0)/\(command)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The existing places a `~/` or absolute pattern names. Absolute ones only when looking outside the home.
    public func expand(_ pattern: String) -> [String] {
        let isHome = pattern.hasPrefix("~/")
        guard isHome || outsideHome else { return [] }
        var current = [isHome ? home.path : ""]
        for part in pattern.split(separator: "/").dropFirst(isHome ? 1 : 0).map(String.init) {
            current = current.flatMap { base -> [String] in
                guard part.contains("*") else { return ["\(base)/\(part)"] }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: base.isEmpty ? "/" : base)) ?? []
                return names.filter { fnmatch(part, $0, 0) == 0 }.map { "\(base)/\($0)" }
            }
        }
        return current.filter { FileManager.default.fileExists(atPath: $0) }
    }
}
