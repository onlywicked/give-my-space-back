import CryptoKit
package import Foundation

/// The one way the app does anything as root: commands of the admin helper (`AdminHelper.script`).
public protocol AdminShell: Sendable {
    /// Runs each helper command as root, in order, like `["remove", "0", "trash", "16777231:42", "/Library/Logs/x"]`.
    /// What they printed, or nil when none ran: the password was not given, or the helper could not be set up.
    func run(_ commands: [[String]]) -> String?
}

/// The admin helper as macOS runs it: through `sudo`, with no password, once it is set up. The first time, and whenever
/// the installed helper is not exactly this app's, macOS's password prompt sets it up first, so it asks once.
public struct AdminHelper: AdminShell {
    public static let installedPath = "/Library/PrivilegedHelperTools/space.boyfrom.givemyspaceback.admin"
    public static let rulesFolder = "/private/etc/sudoers.d"

    let helperPath: String
    let rulesFolder: String
    /// The account and group the helper, its folder and its sudoers file must belong to: root and wheel.
    let owner: (uid: uid_t, gid: gid_t)
    let account: String
    /// Runs a shell script as root behind macOS's password prompt: what it printed, or nil when it did not run.
    let asRoot: @Sendable (String) -> String?
    /// Runs one helper command through `sudo -n`.
    let helper: @Sendable ([String]) -> (status: Int32, output: String)?

    /// The helper at its installed place, for the person using this Mac.
    public init() {
        self.init(
            helperPath: Self.installedPath, rulesFolder: Self.rulesFolder, owner: (0, 0), account: NSUserName(),
            asRoot: PasswordPrompt.run,
            helper: { command in
                ProcessRunner.run("/usr/bin/sudo", ["-n", Self.installedPath] + command, timeout: 1_800).map { ($0.status, $0.output) }
            })
    }

    package init(
        helperPath: String,
        rulesFolder: String,
        owner: (uid: uid_t, gid: gid_t),
        account: String,
        asRoot: @escaping @Sendable (String) -> String?,
        helper: @escaping @Sendable ([String]) -> (status: Int32, output: String)?
    ) {
        self.helperPath = helperPath
        self.rulesFolder = rulesFolder
        self.owner = owner
        self.account = account
        self.asRoot = asRoot
        self.helper = helper
    }

    /// The sudoers file that lets `account` run the helper without a password. Names with a dot are skipped by sudo.
    var rulePath: String { rulesFolder + "/givemyspaceback_" + String(account.map { $0.isLetter || $0.isNumber ? $0 : "_" }) }

    public func run(_ commands: [[String]]) -> String? {
        guard !commands.isEmpty else { return "" }
        if !isInstalled {
            guard install() else { return nil }
        }
        var output = ""
        for command in commands {
            guard let result = helper(command), result.status == 0 else { break }
            output += result.output
        }
        return output.isEmpty ? nil : output
    }

    /// True when the helper is exactly this app's, owned by root and changeable only by root, and this account may run it.
    public var isInstalled: Bool {
        let folder = (helperPath as NSString).deletingLastPathComponent
        guard isRootOnly(helperPath, mode: S_IFREG), isRootOnly(folder, mode: S_IFDIR), isRootOnly(rulePath, mode: S_IFREG),
            let data = FileManager.default.contents(atPath: helperPath)
        else { return false }
        return Data(SHA256.hash(data: data)) == Data(SHA256.hash(data: Data(Self.script.utf8)))
    }

    private func isRootOnly(_ path: String, mode kind: mode_t) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return info.st_mode & S_IFMT == kind && info.st_uid == owner.uid && info.st_gid == owner.gid && info.st_mode & 0o022 == 0
    }

    /// Sets the helper up behind one password prompt. False when the prompt was cancelled or the setup failed.
    func install() -> Bool {
        guard let script = installScript() else { return false }
        return asRoot(script) != nil && isInstalled
    }

    /// The root script that installs the helper and its sudoers file. Both are written to a temporary name beside their
    /// place and moved there only once they check out: the helper by SHA-256, the sudoers file by `visudo`.
    func installScript() -> String? {
        guard account.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return nil }
        let data = Data(Self.script.utf8)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let folder = (helperPath as NSString).deletingLastPathComponent
        let chown = owner.uid == 0 ? "root:wheel" : "\(owner.uid):\(owner.gid)"
        let rule = "\(account) ALL=(root) NOPASSWD: \(helperPath)"
        return """
            set -e
            /bin/mkdir -p \(quote(folder)) \(quote(rulesFolder))
            helper="$(/usr/bin/mktemp \(quote(folder + "/.gmsb.XXXXXX")))"
            rule="$(/usr/bin/mktemp \(quote(rulesFolder + "/.gmsb.XXXXXX")))"
            trap '/bin/rm -f "$helper" "$rule"' EXIT
            /bin/echo \(quote(data.base64EncodedString())) | /usr/bin/base64 -D > "$helper"
            [ "$(/usr/bin/shasum -a 256 "$helper" | /usr/bin/awk '{print $1}')" = \(quote(digest)) ]
            /usr/sbin/chown \(chown) "$helper"
            /bin/chmod 755 "$helper"
            /bin/mv -f "$helper" \(quote(helperPath))
            /usr/bin/printf '%s\\n' \(quote(rule)) > "$rule"
            /usr/sbin/visudo -cf "$rule" > /dev/null
            /usr/sbin/chown \(chown) "$rule"
            /bin/chmod 440 "$rule"
            /bin/mv -f "$rule" \(quote(rulePath))
            echo installed
            """
    }

    /// Takes the helper away: this account's sudoers file, and the helper once no account uses it. No password is asked.
    public func uninstall() -> Bool {
        guard isInstalled, let result = helper(["uninstall"]) else { return false }
        return result.status == 0 && result.output.contains("OK uninstall")
    }

    private func quote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

/// macOS's own administrator prompt, through AppleScript, saying why it asks. AppleScript runs on the main thread, so a
/// call from another thread waits for it there.
enum PasswordPrompt {
    static let reason = "GiveMySpaceBack is setting up its helper, so cleanups that need an administrator stop asking for your password."

    @Sendable static func run(_ script: String) -> String? {
        let source = "do shell script \(appleScriptString(script)) with prompt \(appleScriptString(reason)) with administrator privileges"
        let work = { () -> String? in
            var error: NSDictionary?
            let output = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue
            return error == nil ? output ?? "" : nil
        }
        return Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work)
    }

    static func appleScriptString(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
