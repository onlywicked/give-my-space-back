import Foundation
import TestSupport
import Testing

@testable import CleanEngine

/// Any file name is read as a Codex chat's rollout or refused, without crashing.
@Suite struct CleanFuzzTests {
    @Test func anyFileNameIsReadOrRefused() {
        var fuzz = Fuzz()
        let real = "rollout-2026-06-19T17-16-51-019edf62-259f-7831-b531-172300b5ba56.jsonl.zst"
        for _ in 0..<Fuzz.rounds * 10 {
            let name = fuzz.bool() ? fuzz.mutate(real) : fuzz.string()
            if let id = CodexChats.chatID(inRollout: name) { #expect(UUID(uuidString: id) != nil) }
        }
    }
}
