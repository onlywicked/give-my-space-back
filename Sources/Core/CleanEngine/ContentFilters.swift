import Foundation
import Platform
import RuleFormat

extension Matcher {
    /// The `find` modifiers that read what each item holds or what a tool records about it, in rule order.
    func filteredByContents(_ found: [Candidate], modifiers: FindModifiers, now: Date) -> [Candidate] {
        var all = found
        if let limit = modifiers.largerThan { all = all.filter { Sizer.allocatedBytes(of: $0.url, skipping: access) > limit } }
        if modifiers.onlyUncommitted { all = all.filter { Worktree.hasUncommittedChanges($0.url) } }
        if let spec = modifiers.recordedPathGone { all = all.filter { RecordedPathCheck.isGone($0.url, spec: spec) } }
        if let spec = modifiers.unlessReferenced, !all.isEmpty {
            let references = ReferenceCheck(spec, matcher: self)
            all = all.filter { references.isUnreferenced($0.url) }
        }
        if modifiers.containedInNewer { all = all.filter { ChatProject.isContainedInNewer($0.url) } }
        if modifiers.codexChatGone, !all.isEmpty {
            let chats = CodexChats(home: home)
            all = all.filter { chats.isGone($0.url) }
        }
        if modifiers.codexProject, !all.isEmpty {
            let projects = CodexProjects(home: home)
            all = all.filter { projects.isIdleProject($0.url, now: now) }
        }
        return all
    }
}
