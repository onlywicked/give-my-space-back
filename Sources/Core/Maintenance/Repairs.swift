import Foundation
import Platform

/// Disk images you opened, like an installer's `.dmg`, still mounted under `/Volumes`. macOS's own images (simulator
/// runtimes and system assets) are never touched, and one in use stays mounted: `hdiutil detach` refuses it.
enum DiskImages {
    struct Image: Equatable {
        let path: String
        let mountPoint: String
    }

    static func mounted(in json: String) -> [Image] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let images = object["images"] as? [[String: Any]]
        else { return [] }
        return images.compactMap { image in
            guard let path = image["image-path"] as? String,
                !path.hasPrefix("/System/"), !path.hasPrefix("/Library/"), !path.hasPrefix("/private/"),
                let mount = (image["system-entities"] as? [[String: Any]] ?? []).compactMap({ $0["mount-point"] as? String })
                    .first(where: { $0.hasPrefix("/Volumes/") })
            else { return nil }
            return Image(path: path, mountPoint: mount)
        }
    }

    static func infoLive() -> String? {
        guard let result = ProcessRunner.run("/usr/bin/hdiutil", ["info", "-plist"], timeout: 30), result.status == 0,
            let data = result.output.data(using: .utf8),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
            let json = try? JSONSerialization.data(withJSONObject: plist)
        else { return nil }
        return String(decoding: json, as: UTF8.self)
    }

    static func ejectLive(_ mountPoint: String) -> Bool {
        ProcessRunner.run("/usr/bin/hdiutil", ["detach", mountPoint], timeout: 60)?.status == 0
    }

    static func check(_ env: MaintenanceEnvironment) -> TaskCheck {
        guard let info = env.diskImages() else { return .skip("Could not list the disk images") }
        let count = mounted(in: info).count
        // Never ticked for you: an image you opened may still be in use.
        return count == 0 ? .skip("None found") : .ready(note: "\(count) mounted")
    }

    static func eject(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        guard let info = env.diskImages() else {
            return MaintenanceResult(taskID: taskID, succeeded: false, message: "Could not list the disk images")
        }
        let images = mounted(in: info)
        let ejected = images.filter { env.ejectDiskImage($0.mountPoint) }.count
        let busy = images.count - ejected
        return MaintenanceResult(
            taskID: taskID, succeeded: true,
            message: busy == 0 ? "Ejected \(ejected)" : "Ejected \(ejected); \(busy) \(busy == 1 ? "is" : "are") in use")
    }
}

/// Command links in your own command folders that point at nothing, left when a tool was removed. Homebrew's folders
/// are left to Homebrew, and a link to a disk that is not connected stays.
enum BrokenCommandLinks {
    static func folders(_ env: MaintenanceEnvironment) -> [URL] {
        [".local/bin", "bin"].map { env.home.appendingPathComponent($0, isDirectory: true) }
    }

    static func find(_ env: MaintenanceEnvironment) -> [URL] {
        let fm = FileManager.default
        return folders(env).flatMap { folder -> [URL] in
            ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted().compactMap { name in
                let link = folder.appendingPathComponent(name)
                guard let destination = try? fm.destinationOfSymbolicLink(atPath: link.path) else { return nil }
                let target = destination.hasPrefix("/") ? destination : folder.appendingPathComponent(destination).standardizedFileURL.path
                return BrokenLaunchAgents.isGone(target) ? link : nil
            }
        }
    }

    static func remove(taskID: String, _ env: MaintenanceEnvironment) -> MaintenanceResult {
        let links = find(env)
        let failed = links.filter { (try? env.trash.move($0)) == nil }.count
        return MaintenanceResult(
            taskID: taskID, succeeded: failed == 0,
            message: failed == 0 ? "Moved \(links.count) to the Trash" : "\(failed) could not be moved")
    }
}
