import Foundation

/// Builds a safe FTS5 MATCH expression from free-text. Each alphanumeric token
/// becomes a quoted prefix term; tokens are implicitly ANDed. Non-alphanumeric
/// characters are separators, so the result never contains FTS5 operators.
enum LibraryQuery {
    static func ftsMatch(for query: String) -> String {
        let tokens = query.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !tokens.isEmpty else { return "" }
        return tokens.map { "\"\($0)\"*" }.joined(separator: " ")
    }
}
