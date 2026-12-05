import CoreServices
public import Foundation

/// Whether anything in a folder was opened or added in the last year, by Spotlight's last-used and date-added dates:
/// a file's change date says nothing about a movie watched last week. One match is enough, so the search stops there.
public enum RecentUse {
    public static let live: @Sendable (URL) -> Bool = { usedInLastYear($0) }

    public static func usedInLastYear(_ url: URL) -> Bool {
        let text = "kMDItemLastUsedDate >= $time.today(-365) || kMDItemDateAdded >= $time.today(-365)"
        guard let query = MDQueryCreate(kCFAllocatorDefault, text as CFString, nil, nil) else { return false }
        MDQuerySetSearchScope(query, [url.path] as CFArray, 0)
        MDQuerySetMaxCount(query, 1)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return false }
        return MDQueryGetResultCount(query) > 0
    }
}
