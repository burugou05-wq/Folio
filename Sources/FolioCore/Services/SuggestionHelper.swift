import Foundation

/// Filters and ranks tag, character, artist, and series suggestions across the full library.
public enum SuggestionHelper {
    private static let delimiters: [Character] = [",", "、"]

    /// Returns the trailing token being typed after the last comma or ideographic comma.
    public static func extractActiveQuery(_ rawInput: String) -> String {
        let trimmedAll = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else { return "" }
        if let lastIndex = rawInput.lastIndex(where: { delimiters.contains($0) }) {
            let after = rawInput.index(after: lastIndex)
            return String(rawInput[after...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmedAll
    }

    /// Removes the trailing search query after picking a suggestion, preserving earlier comma-delimited entries.
    public static func stripActiveQuery(_ rawInput: String) -> String {
        guard !rawInput.isEmpty,
              let lastIndex = rawInput.lastIndex(where: { delimiters.contains($0) }) else {
            return ""
        }
        let prefix = String(rawInput[..<lastIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? "" : "\(prefix), "
    }

    /// Filters candidates against `query` (if non-empty), excluding items in `exclude`,
    /// prioritizing prefix matches over substring matches while preserving existing frequency order within each tier.
    public static func filterSuggestions(
        candidates: [String],
        query: String,
        exclude: Set<String> = [],
        limit: Int = 8
    ) -> [String] {
        guard limit > 0 else { return [] }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let loweredQuery = trimmedQuery.lowercased()
        var seen: Set<String> = []

        if loweredQuery.isEmpty {
            var top: [String] = []
            top.reserveCapacity(limit)
            for raw in candidates {
                let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !candidate.isEmpty, !exclude.contains(candidate), seen.insert(candidate).inserted else {
                    continue
                }
                top.append(candidate)
                if top.count >= limit { break }
            }
            return top
        }

        var prefixMatches: [String] = []
        var containsMatches: [String] = []

        for raw in candidates {
            let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !candidate.isEmpty, !exclude.contains(candidate), seen.insert(candidate).inserted else {
                continue
            }
            let loweredCandidate = candidate.lowercased()
            if loweredCandidate.hasPrefix(loweredQuery) {
                prefixMatches.append(candidate)
                if prefixMatches.count >= limit { break }
            } else if loweredCandidate.contains(loweredQuery) {
                containsMatches.append(candidate)
            }
        }

        if prefixMatches.count >= limit {
            return Array(prefixMatches.prefix(limit))
        }

        let remaining = limit - prefixMatches.count
        prefixMatches.append(contentsOf: containsMatches.prefix(remaining))
        return prefixMatches
    }
}
