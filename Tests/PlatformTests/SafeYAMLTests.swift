import TestSupport
import Testing

@testable import Platform

@Suite struct SafeYAMLTests {
    @Test func aKeyThatIsNotTextIsRefusedInsteadOfCrashing() throws {
        // Yams force-unwraps every map key as text, so these would stop the app.
        for yaml in ["{[a]: 1}", "? [a, b]\n: c\n", "outer:\n  {x: 1}: y\n", "- {[1]: 2}\n"] {
            #expect(throws: SafeYAML.KeyNotText.self) { try SafeYAML.load(yaml: yaml) }
        }
    }

    @Test func ordinaryYAMLLoadsAsItDidBefore() throws {
        let map = try #require(try SafeYAML.load(yaml: "id: a\nlist: [1, two]\nnested:\n  key: true\n") as? [String: Any])
        #expect(map["id"] as? String == "a")
        #expect((map["list"] as? [Any])?.count == 2)
        #expect((map["nested"] as? [String: Any])?["key"] as? Bool == true)
        #expect(try SafeYAML.load(yaml: "") == nil)
    }
}

@Suite struct SafeYAMLFuzzTests {
    @Test func anyTextIsLoadedOrRefusedWithoutCrashing() {
        let seeds = ["a: 1\n", "{a: [1, 2]}", "? [a]\n: b\n", "- &x {k: v}\n- *x\n", "<<: {a: 1}\nb: 2\n", "a: !!binary aGVsbG8=\n"]
        var fuzz = Fuzz()
        for _ in 0..<Fuzz.rounds * 10 {
            _ = try? SafeYAML.load(yaml: fuzz.bool() ? fuzz.mutate(fuzz.pick(seeds)) : fuzz.string())
        }
    }
}
