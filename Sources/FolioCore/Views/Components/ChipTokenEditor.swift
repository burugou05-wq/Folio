import SwiftUI

public struct ChipTokenEditor: View {
    public let title: String
    public let placeholder: String
    public let items: [String]
    public let suggestions: [String]
    public var onAdd: (String) -> Void
    public var onRemove: (String) -> Void
    public var onSelect: ((String) -> Void)?

    @State private var inputText: String = ""

    public init(
        title: String,
        placeholder: String,
        items: [String],
        suggestions: [String] = [],
        onAdd: @escaping (String) -> Void,
        onRemove: @escaping (String) -> Void,
        onSelect: ((String) -> Void)? = nil
    ) {
        self.title = title
        self.placeholder = placeholder
        self.items = items
        self.suggestions = suggestions
        self.onAdd = onAdd
        self.onRemove = onRemove
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !title.isEmpty {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !items.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(items, id: \.self) { item in
                        HStack(spacing: 4) {
                            if let onSelect {
                                Button {
                                    onSelect(item)
                                } label: {
                                    Text(item)
                                        .font(.caption)
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text(item)
                                    .font(.caption)
                            }

                            Button {
                                onRemove(item)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                    }
                }
            }

            HStack(spacing: 6) {
                TextField(placeholder, text: $inputText, prompt: Text(placeholder))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(commitInput)
                Button("追加") {
                    commitInput()
                }
                .controlSize(.small)
                .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            let activeQuery = SuggestionHelper.extractActiveQuery(inputText)
            let availableSuggestions = SuggestionHelper.filterSuggestions(
                candidates: suggestions,
                query: activeQuery,
                exclude: Set(items),
                limit: 8
            )
            if !availableSuggestions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(availableSuggestions, id: \.self) { suggestion in
                            Button("+ \(suggestion)") {
                                onAdd(suggestion)
                                inputText = SuggestionHelper.stripActiveQuery(inputText)
                            }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                        }
                    }
                }
            }
        }
    }

    private func commitInput() {
        let parts = inputText
            .split(whereSeparator: { $0 == "," || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        for part in parts {
            onAdd(part)
        }
        inputText = ""
    }
}
