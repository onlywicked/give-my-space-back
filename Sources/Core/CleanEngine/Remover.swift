import Foundation
public import Platform
public import RuleFormat

public enum RemovalStatus: String, Codable, Sendable {
    case trashed, deleted, emptied, skipped
}

public struct RemovalOutcome: Codable, Equatable, Sendable {
    public let findingID: String
    public let path: String
    public let status: RemovalStatus
    public let reason: String?
    public let trashURL: String?
    public let bytesFreedNow: Int64
    public let dryRun: Bool

    public init(
        findingID: String, path: String, status: RemovalStatus, reason: String?, trashURL: String?, bytesFreedNow: Int64, dryRun: Bool
    ) {
        self.findingID = findingID
        self.path = path
        self.status = status
        self.reason = reason
        self.trashURL = trashURL
        self.bytesFreedNow = bytesFreedNow
        self.dryRun = dryRun
    }
}

/// Removes findings after checking each one again: it still exists, is still safe,
/// still matches its rule, and no guard now says to keep it.
public struct Remover: Sendable {
    public let rules: [LoadedRule]
    public let matcher: Matcher
    public let state: any SystemState
    public let safety: PathSafety
    public let trash: Trash
    public let lock: OperationLock
    public let protected: ProtectedItems
    /// Removes admin rules' findings as root, behind one password prompt per cleanup.
    public let adminShell: any AdminShell

    /// `lock` defaults to the one for `matcher.home`, shared by the app and the CLI.
    public init(
        rules: [LoadedRule],
        matcher: Matcher,
        state: any SystemState,
        safety: PathSafety,
        trash: Trash = .system,
        lock: OperationLock? = nil,
        protected: ProtectedItems? = nil,
        adminShell: any AdminShell = AdminHelper()
    ) {
        self.adminShell = adminShell
        self.protected = protected ?? .none(home: matcher.home)
        self.rules = rules
        self.matcher = matcher
        self.state = state
        self.safety = safety
        self.trash = trash
        self.lock = lock ?? OperationLock(home: matcher.home)
    }

    /// Removes findings while holding the operation lock; when another removal holds it, every finding is skipped.
    /// A dry run moves nothing and needs no lock.
    public func remove(_ findings: [Finding], mode: RemovalMode, dryRun: Bool) -> [RemovalOutcome] {
        if dryRun { return removeHoldingLock(findings, mode: mode, dryRun: true) }
        switch lock.run("Clean", { removeHoldingLock(findings, mode: mode, dryRun: false) }) {
        case .done(let outcomes):
            return outcomes
        case .busy(let holder):
            return findings.map {
                RemovalOutcome(
                    findingID: $0.id, path: $0.path, status: .skipped, reason: "another cleanup is running (\(holder))", trashURL: nil,
                    bytesFreedNow: 0, dryRun: false)
            }
        }
    }

    /// Moves `url` aside to a hidden name beside it and returns the new place, when it is still the item the scan saw.
    /// The rename is atomic, so what gets deleted is exactly what was checked; anything else is moved back untouched.
    static func claim(_ url: URL, expecting identity: FileIdentity) -> URL? {
        let staged = url.deletingLastPathComponent().appendingPathComponent(".gmsb-removing-\(UUID().uuidString)")
        guard renamex_np(url.path, staged.path, UInt32(RENAME_EXCL)) == 0 else { return nil }
        if FileIdentity(of: staged) == identity { return staged }
        _ = renamex_np(staged.path, url.path, UInt32(RENAME_EXCL))
        return nil
    }

    /// Why a finding cannot be removed now, before its rule is matched again: gone, changed since the scan, protected, or unsafe.
    private func refusal(for finding: Finding, at url: URL, admin: Bool) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return "missing" }
        guard let scanned = finding.identity else { return "scan again before removing" }
        guard FileIdentity(of: url) == scanned else { return "changed since the scan; scan again" }
        if protected.protects(path: url.path, ruleID: finding.ruleID) { return KeepReason.protected.rawValue }
        if case .refused(let why) = admin ? safety.checkSystem(url) : safety.check(url) { return why }
        return nil
    }

    /// The chosen mode is for Safe items. A Review item always goes to the Trash, so it can be put back. An item already in
    /// the Trash, or in iCloud Drive's, can only be deleted: moving it to the Trash again frees nothing.
    private func removalMode(for url: URL, safety: Safety, chosen: RemovalMode) -> RemovalMode {
        let trashes = [".Trash", PathSafety.iCloudTrash].map { matcher.home.appendingPathComponent($0).standardizedFileURL.path + "/" }
        if trashes.contains(where: url.standardizedFileURL.path.hasPrefix) { return .delete }
        return safety == .checkFirst ? .trash : chosen
    }

    /// What the rule matches right now, to check a finding still belongs to it.
    private func matchesNow(_ rule: Rule) -> [Candidate] {
        matcher.candidates(for: rule.find, modifiers: rule.modifiers, now: state.now(), installed: state.installedBundleIDs).found
    }

    private func removeHoldingLock(_ findings: [Finding], mode: RemovalMode, dryRun: Bool) -> [RemovalOutcome] {
        let byID = Dictionary(rules.map { ($0.rule.id, $0) }, uniquingKeysWith: { first, _ in first })
        var candidatesByRule: [String: [Candidate]] = [:]
        var admin: [(index: Int, item: RootRemoval.Item, bytes: Int64)] = []

        var outcomes = findings.enumerated().map { index, finding in
            func skip(_ reason: String) -> RemovalOutcome {
                RemovalOutcome(
                    findingID: finding.id, path: finding.path, status: .skipped, reason: reason, trashURL: nil, bytesFreedNow: 0,
                    dryRun: dryRun)
            }
            if let kept = finding.keptReason { return skip(kept.rawValue) }
            guard let loaded = byID[finding.ruleID] else { return skip("rule not loaded") }
            if loaded.rule.safety == .manual { return skip(KeepReason.manual.rawValue) }
            let url = URL(fileURLWithPath: finding.path)
            if let reason = refusal(for: finding, at: url, admin: loaded.rule.admin) { return skip(reason) }

            if candidatesByRule[loaded.rule.id] == nil { candidatesByRule[loaded.rule.id] = matchesNow(loaded.rule) }
            guard let candidate = candidatesByRule[loaded.rule.id]?.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL })
            else {
                return skip("no longer matches its rule")
            }
            if let reason = Guards.keepReason(for: candidate, guards: loaded.rule.keepIf, state: state, home: matcher.home) {
                return skip(reason.rawValue)
            }

            let bytes = Sizer.allocatedBytes(of: url, skipping: matcher.access)
            if loaded.rule.emptiesInPlace {
                return dryRun ? emptied(finding, bytes: bytes, dryRun: true) : empty(finding, at: url, bytes: bytes)
            }
            let mode = removalMode(for: url, safety: loaded.rule.safety, chosen: mode)
            let status: RemovalStatus = mode == .trash ? .trashed : .deleted
            if dryRun {
                return RemovalOutcome(
                    findingID: finding.id, path: finding.path, status: status, reason: nil, trashURL: nil,
                    bytesFreedNow: mode == .delete ? bytes : 0, dryRun: true)
            }
            if loaded.rule.admin, let identity = finding.identity {
                admin.append((index, RootRemoval.Item(id: finding.id, path: url.path, identity: identity, toTrash: mode == .trash), bytes))
                return skip("did not finish")
            }
            return removeHere(finding, at: url, mode: mode, bytes: bytes)
        }
        if !admin.isEmpty { removeAsAdmin(admin, findings: findings, into: &outcomes) }
        if !dryRun {
            let bytes = Dictionary(findings.map { ($0.id, $0.bytes) }, uniquingKeysWith: { a, _ in a })
            OperationsLog(home: matcher.home).append(
                outcomes.filter { $0.status != .skipped }.map {
                    OperationsLog.Entry(area: "Clean", action: $0.status.rawValue, bytes: bytes[$0.findingID] ?? 0, path: $0.path)
                })
        }
        return outcomes
    }

    /// Removes one checked finding as this user: to the Trash, or deleted after claiming it is still the scanned item.
    private func removeHere(_ finding: Finding, at url: URL, mode: RemovalMode, bytes: Int64) -> RemovalOutcome {
        func skip(_ reason: String) -> RemovalOutcome {
            RemovalOutcome(
                findingID: finding.id, path: finding.path, status: .skipped, reason: reason, trashURL: nil, bytesFreedNow: 0,
                dryRun: false)
        }
        // A linked worktree has a record in its main repository. Moving to the Trash leaves it, so Put Back works;
        // deleting removes only this worktree's record.
        let worktreeAdmin = Worktree.adminDirectory(of: url)
        do {
            switch mode {
            case .trash:
                let trashed = try trash.move(url)
                // Moving to the Trash keeps the item's identity. Anything else means the path changed at the last
                // moment; put it back where it was, without replacing whatever is there now.
                guard FileIdentity(of: trashed) == finding.identity else {
                    let restored = renamex_np(trashed.path, url.path, UInt32(RENAME_EXCL)) == 0
                    return skip(
                        restored
                            ? "changed since the scan; scan again" : "changed since the scan; it is in the Trash at \(trashed.path)")
                }
                return RemovalOutcome(
                    findingID: finding.id, path: finding.path, status: .trashed, reason: nil,
                    trashURL: trashed.path, bytesFreedNow: 0, dryRun: false)
            case .delete:
                guard let identity = finding.identity, let claimed = Self.claim(url, expecting: identity) else {
                    return skip("changed since the scan; scan again")
                }
                try FileManager.default.removeItem(at: claimed)
                if let worktreeAdmin { Worktree.forget(adminDirectory: worktreeAdmin, removedWorktree: url) }
                return RemovalOutcome(
                    findingID: finding.id, path: finding.path, status: .deleted, reason: nil,
                    trashURL: nil, bytesFreedNow: bytes, dryRun: false)
            }
        } catch {
            return skip("could not remove: \(error.localizedDescription)")
        }
    }

    /// Runs the one root script for every admin finding and records what it did to each.
    private func removeAsAdmin(
        _ admin: [(index: Int, item: RootRemoval.Item, bytes: Int64)], findings: [Finding], into outcomes: inout [RemovalOutcome]
    ) {
        let output = adminShell.run(RootRemoval.commands(for: admin.map(\.item)))
        let results = RootRemoval.results(output: output)
        for entry in admin {
            let finding = findings[entry.index]
            let reason: String
            switch results[entry.item.id] {
            case .removed(let trashed):
                outcomes[entry.index] = RemovalOutcome(
                    findingID: finding.id, path: finding.path, status: entry.item.toTrash ? .trashed : .deleted, reason: nil,
                    trashURL: trashed, bytesFreedNow: entry.item.toTrash ? 0 : entry.bytes, dryRun: false)
                continue
            case .changed: reason = "changed since the scan; scan again"
            case .refused: reason = "not a place GiveMySpaceBack changes as an administrator"
            case .failed: reason = "could not remove"
            case nil: reason = output == nil ? "the password was not given" : "did not finish"
            }
            outcomes[entry.index] = RemovalOutcome(
                findingID: finding.id, path: finding.path, status: .skipped, reason: reason, trashURL: nil, bytesFreedNow: 0,
                dryRun: false)
        }
    }
}
