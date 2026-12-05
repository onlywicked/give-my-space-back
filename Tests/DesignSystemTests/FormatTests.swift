import Testing

@testable import DesignSystem

struct FormatTests {
    @Test func sizesShowThreeDigitsAtMost() {
        #expect(Format.bytes(491_540_000_000) == "492 GB")
        #expect(Format.bytes(21_430_000_000) == "21.4 GB")
        #expect(Format.bytes(4_600_000_000) == "4.6 GB")
        #expect(Format.bytes(9_000_000_000) == "9 GB")
        #expect(Format.bytes(812_000_000) == "812 MB")
        #expect(Format.bytes(1_250_000_000_000) == "1.25 TB")
        #expect(Format.bytes(999_600_000) == "1 GB", "rounding up moves to the next unit")
    }

    @Test func smallSizes() {
        #expect(Format.bytes(0) == "Zero KB")
        #expect(Format.bytes(512) == "1 KB")
        #expect(Format.bytes(61_440) == "61.4 KB")
    }
}
