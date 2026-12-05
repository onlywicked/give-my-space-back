public import Foundation

extension URL {
    /// A URL written in the source code. An invalid literal is a programming error caught the first time it runs in tests.
    public init(literal: StaticString) {
        guard let url = URL(string: "\(literal)") else { preconditionFailure("Invalid URL literal: \(literal)") }
        self = url
    }
}
