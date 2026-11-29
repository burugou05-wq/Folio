import SwiftUI

/// Horizontal scrolling single-value suggestion chips filtered dynamically by the active input.
public struct SingleValueSuggestionsRow: View {
    public let candidates: [String]
    public let query: String
    public let currentValue: String
    public var onSelect: (String) -> Void

    public init(
        candidates: [String],
        query: String,
        currentValue: String,
        onSelect: @escaping (String) -> Void
    ) {
        self.candidates = candidates
        self.query = query
        self.currentValue = currentValue
        self.onSelect = onSelect
    }

    public var body: some View {
        let trimmedCurrent = currentValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = SuggestionHelper.filterSuggestions(
            candidates: candidates,
            query: query,
            exclude: trimmedCurrent.isEmpty ? [] : [trimmedCurrent],
            limit: 8
        )

        if !filtered.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(filtered, id: \.self) { item in
                        Button(item) {
                            onSelect(item)
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                }
            }
        }
    }
}
