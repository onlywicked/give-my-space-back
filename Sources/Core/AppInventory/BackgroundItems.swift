public import Foundation
import Platform

/// What macOS's background items database (the source of System Settings, Login Items) says about this user's login
/// items, and who made each background service. Read from the file, which every user may read; nothing is changed.
public struct BackgroundItems: Equatable, Sendable {
    /// An app's login item, shown in System Settings under Open at Login.
    public struct LoginItem: Identifiable, Equatable, Sendable {
        public var id: String { identifier }
        public let identifier: String
        public let name: String
        public let developer: String?
        /// The login item's own bundle id, to find the app it belongs to.
        public let bundleID: String?
        /// Turned on, so it opens when you log in.
        public let isOn: Bool
    }

    public let loginItems: [LoginItem]
    /// The developer of each background service, by the path of its launchd file.
    public let developerByPlist: [String: String]

    public static let folder = URL(fileURLWithPath: "/private/var/db/com.apple.backgroundtaskmanagement", isDirectory: true)

    /// The newest database, `BackgroundItems-v<N>.btm` with the highest N.
    public static func latestFile(in folder: URL = folder) -> URL? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let versions = names.compactMap { name -> (Int, String)? in
            guard name.hasPrefix("BackgroundItems-v"), name.hasSuffix(".btm"),
                let version = Int(name.dropFirst("BackgroundItems-v".count).dropLast(".btm".count))
            else { return nil }
            return (version, name)
        }
        return versions.max { $0.0 < $1.0 }.map { folder.appendingPathComponent($0.1) }
    }

    /// The items stored for `user`, the person's account UUID; nil when the file is not a database this can read.
    public static func read(_ file: URL, user: String) -> Self? {
        guard let data = try? Data(contentsOf: file),
            let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data)
        else { return nil }
        unarchiver.requiresSecureCoding = false
        unarchiver.setClass(Record.self, forClassName: "ItemRecord")
        unarchiver.setClass(Store.self, forClassName: "Storage")
        unarchiver.setClass(Settings.self, forClassName: "BTMUserSettings")
        defer { unarchiver.finishDecoding() }
        guard let store = unarchiver.decodeObject(forKey: "store") as? Store,
            let records = store.byUser[user]
        else { return nil }
        let logins = records.filter { $0.type & 0x4 != 0 }.map {
            LoginItem(
                identifier: $0.identifier, name: $0.name ?? $0.identifier, developer: $0.developer, bundleID: $0.bundleID,
                isOn: $0.disposition & 0x1 != 0)
        }
        // Services for everyone are filed under macOS's own accounts, so who made each comes from every account's records.
        var developers: [String: String] = [:]
        for record in store.byUser.values.joined() where record.type & 0x18 != 0 {
            guard let path = record.url?.path, let developer = record.developer else { continue }
            developers[path] = developer
        }
        return Self(loginItems: logins, developerByPlist: developers)
    }

    /// This user's account UUID, which the database files items under.
    public static func currentUser() -> String? {
        guard let result = ProcessRunner.run("/usr/bin/dsmemberutil", ["getuuid", "-u", String(getuid())], timeout: 10),
            result.status == 0
        else { return nil }
        return UUID(uuidString: result.output.trimmingCharacters(in: .whitespacesAndNewlines))?.uuidString
    }

    /// The live database for this user, or empty when it cannot be read.
    public static func live() -> Self {
        guard let file = latestFile(), let user = currentUser(), let items = read(file, user: user) else {
            return Self(loginItems: [], developerByPlist: [:])
        }
        return items
    }
}

/// One `ItemRecord`: the keys this reads, with their meaning from System Settings.
@objc(GMSBBackgroundRecord) private final class Record: NSObject, NSCoding {
    let type: Int
    let disposition: Int
    let name: String?
    let developer: String?
    let identifier: String
    let url: URL?
    let bundleID: String?

    required init?(coder: NSCoder) {
        type = coder.decodeInteger(forKey: "type")
        disposition = coder.decodeInteger(forKey: "disposition")
        name = coder.decodeObject(forKey: "name") as? String
        developer = coder.decodeObject(forKey: "developerName") as? String
        identifier = coder.decodeObject(forKey: "identifier") as? String ?? ""
        url = (coder.decodeObject(forKey: "url") as? NSURL) as URL?
        bundleID = coder.decodeObject(forKey: "bundleIdentifier") as? String
    }

    func encode(with coder: NSCoder) {}
}

@objc(GMSBBackgroundStore) private final class Store: NSObject, NSCoding {
    let byUser: [String: [Record]]

    required init?(coder: NSCoder) {
        let raw = coder.decodeObject(forKey: "itemsByUserIdentifier") as? [AnyHashable: Any] ?? [:]
        var byUser: [String: [Record]] = [:]
        for (key, value) in raw {
            guard let records = value as? [Any] else { continue }
            byUser[String(describing: key)] = records.compactMap { $0 as? Record }
        }
        self.byUser = byUser
    }

    func encode(with coder: NSCoder) {}
}

/// Read only so the archive opens; nothing in it is used.
@objc(GMSBBackgroundSettings) private final class Settings: NSObject, NSCoding {
    required init?(coder: NSCoder) {}
    func encode(with coder: NSCoder) {}
}
