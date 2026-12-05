package import CleanEngine
package import Platform
package import RuleFormat

/// A small world: a fake home with two Next.js projects and a cache, plus its rules.
package struct World {
    package let home: TempDir
    package let rules: [LoadedRule]
    package let matcher: Matcher

    package init(extraRules: [String] = []) throws {
        home = try TempDir()
        try home.write("code/idle/next.config.mjs")
        try home.write("code/idle/.next/cache/a.bin", String(repeating: "a", count: 50_000))
        try home.write("code/busy/next.config.mjs")
        try home.write("code/busy/.next/cache/b.bin", String(repeating: "b", count: 20_000))
        try home.write(".bun/install/cache/pkg/index.js", String(repeating: "c", count: 30_000))
        try home.write(
            "rules/developer/nextjs-build-output/rule.yaml",
            ruleYAML(
                id: "dev.nextjs.build-output",
                find: "  directory: .next\n  next-to-any: [next.config.mjs]",
                extra: "keep-if:\n  - in-use"
            ))
        try home.write(
            "rules/app-caches/bun-install-cache/rule.yaml",
            ruleYAML(
                id: "caches.bun.install-cache", category: "app-caches", find: "  paths: [~/.bun/install/cache]"
            ))
        for (index, yaml) in extraRules.enumerated() {
            try home.write("custom/extra-\(index)/rule.yaml", yaml)
        }
        let loaded = RuleLoader.load(packs: home.path("rules"), custom: home.path("custom"))
        precondition(loaded.errors.isEmpty, "\(loaded.errors)")
        rules = loaded.rules
        matcher = Matcher(home: home.url, projectRoots: [home.path("code")], safety: PathSafety(home: home.url))
    }

    package func state(busy: Bool = true) -> FixedSystemState {
        FixedSystemState(workingDirectories: busy ? [home.path("code/busy")] : [])
    }
}
