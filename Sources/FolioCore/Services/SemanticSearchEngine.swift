import Foundation
import NaturalLanguage

public struct SemanticSearchEngine: Sendable {
    // Lightweight bilingual concept bridge connecting Japanese illustration search terms
    // with Apple Vision classification identifiers and color descriptors.
    private static let conceptBridge: [(ja: [String], en: [String])] = [
        (["夜", "夜空", "夜景", "深夜", "星空", "月夜"], ["night", "nightsky", "starry", "moon", "dark", "sky", "outdoor", "夜", "暗い"]),
        (["空", "青空", "雲", "夕焼け", "夕暮れ"], ["sky", "cloud", "clouds", "sunset", "sunrise", "outdoor", "blue", "青", "水色"]),
        (["海", "水", "水中", "水面", "浜辺", "夏"], ["sea", "ocean", "water", "beach", "wave", "coast", "blue", "水色", "青"]),
        (["森", "木", "自然", "森林", "植物", "花", "桜"], ["forest", "tree", "trees", "plant", "flower", "blossom", "leaf", "nature", "green", "緑"]),
        (["街", "都市", "建物", "背景", "室内", "部屋"], ["city", "building", "architecture", "street", "room", "interior", "urban"]),
        (["人物", "女の子", "男の子", "キャラクター", "顔", "ポートレート", "立ち絵"], ["person", "portrait", "face", "human", "girl", "boy", "character", "people"]),
        (["猫", "ねこ", "動物", "犬", "鳥"], ["cat", "feline", "animal", "dog", "bird", "pet", "wildlife"]),
        (["食べ物", "料理", "スイーツ", "お菓子", "カフェ"], ["food", "dish", "dessert", "cake", "drink", "coffee", "fruit"]),
        (["モノクロ", "白黒", "線画", "ラフ", "スケッチ"], ["monochrome", "sketch", "drawing", "illustration", "art", "black", "white", "モノクロ"]),
        (["イラスト", "絵", "アート", "絵画"], ["illustration", "art", "painting", "drawing", "anime", "cartoon"]),
        (["赤", "紅", "炎", "朱"], ["red", "crimson", "fire", "flame", "赤", "暖色"]),
        (["青", "蒼", "藍", "紺", "青い"], ["blue", "azure", "indigo", "cyan", "青", "水色", "寒色"]),
        (["緑", "翠", "みどり"], ["green", "emerald", "forest", "緑"]),
        (["黄", "金", "光"], ["yellow", "gold", "bright", "light", "黄", "明るい"]),
        (["紫", "バイオレット"], ["purple", "violet", "lavender", "紫"]),
        (["ピンク", "桃", "桜色", "淡いピンク"], ["pink", "rose", "sakura", "桃", "淡い"]),
        (["暗い", "ダーク", "闇", "影", "暗い雰囲気"], ["dark", "shadow", "night", "暗い", "夜"]),
        (["明るい", "爽やか", "透明感"], ["bright", "light", "clear", "vivid", "明るい", "鮮やか", "水色", "淡い"]),
        (["淡い", "パステル", "優しい", "柔らか"], ["pastel", "soft", "pale", "淡い"]),
        (["ファンタジー", "魔法", "剣", "ファンタジー風"], ["fantasy", "magic", "sword", "costume", "castle", "dragon"]),
        (["SF", "メカ", "ロボット", "サイバー", "未来"], ["robot", "machine", "cyber", "futuristic", "technology", "vehicle"])
    ]

    public init() {}

    public func search(
        query: String,
        in artworks: [Artwork],
        mode: SearchMode
    ) -> [ArtworkSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return artworks.map { ArtworkSearchResult(artwork: $0, score: 1.0, matchReasons: []) }
        }

        switch mode {
        case .text:
            return textSearch(query: trimmed, in: artworks)
        case .ai:
            return aiSearch(query: trimmed, in: artworks)
        }
    }

    /// Unified search combining strict metadata matching (prioritized) and on-device AI/color/tone matching.
    public func unifiedSearch(
        query: String,
        in artworks: [Artwork]
    ) -> [ArtworkSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return artworks.map { ArtworkSearchResult(artwork: $0, score: 1.0, matchReasons: []) }
        }

        let textResults = textSearch(query: trimmed, in: artworks)
        let aiResults = aiSearch(query: trimmed, in: artworks)

        let textByID = Dictionary(uniqueKeysWithValues: textResults.map { ($0.id, $0) })
        let aiByID = Dictionary(uniqueKeysWithValues: aiResults.map { ($0.id, $0) })

        var seen: Set<UUID> = []
        var merged: [ArtworkSearchResult] = []

        for textHit in textResults {
            seen.insert(textHit.id)
            let aiHit = aiByID[textHit.id]
            let bonusReasons = (aiHit?.matchReasons ?? []).filter { $0 != "メタデータ一致" && $0 != "意味の近いメタデータ" }
            var combinedReasons = textHit.matchReasons
            for reason in bonusReasons where !combinedReasons.contains(reason) {
                combinedReasons.append(reason)
            }
            let combinedScore = 10.0 + textHit.score * 2.0 + (aiHit?.score ?? 0.0) * 0.5
            merged.append(ArtworkSearchResult(
                artwork: textHit.artwork,
                score: combinedScore,
                matchReasons: combinedReasons
            ))
        }

        for aiHit in aiResults where !seen.contains(aiHit.id) {
            // Avoid weak embedding-only noise when text matches already exist or similarity is borderline
            if textByID[aiHit.id] == nil {
                merged.append(aiHit)
            }
        }

        return merged.sorted { $0.score > $1.score }
    }

    public func findVisuallySimilar(
        to target: Artwork,
        in artworks: [Artwork],
        limit: Int = 24
    ) -> [ArtworkSearchResult] {
        guard let targetAnalysis = target.visualAnalysis else {
            return []
        }

        var results: [ArtworkSearchResult] = []
        for candidate in artworks where candidate.id != target.id {
            guard let candidateAnalysis = candidate.visualAnalysis else {
                continue
            }

            let similarity: Double
            if let targetFP = targetAnalysis.featurePrintData,
               let candidateFP = candidateAnalysis.featurePrintData,
               let distance = VisualIndexer.distanceBetween(featurePrintData: targetFP, and: candidateFP) {
                // Typical Vision feature-print distances range roughly 0.0...25.0
                similarity = max(0.0, 1.0 - Double(distance) / 22.0)
            } else {
                // Fallback when featurePrintData is unavailable: compare color & tone profile
                let targetColors = Set(targetAnalysis.colorTags)
                let candColors = Set(candidateAnalysis.colorTags)
                let unionCount = targetColors.union(candColors).count
                let jaccard = unionCount > 0 ? Double(targetColors.intersection(candColors).count) / Double(unionCount) : 0.0
                let brightSim = 1.0 - abs(targetAnalysis.averageBrightness - candidateAnalysis.averageBrightness)
                let satSim = 1.0 - abs(targetAnalysis.averageSaturation - candidateAnalysis.averageSaturation)
                similarity = 0.55 * jaccard + 0.25 * brightSim + 0.20 * satSim
            }

            var reasons: [String] = []
            let sharedColors = Set(targetAnalysis.colorTags).intersection(candidateAnalysis.colorTags)
            if !sharedColors.isEmpty {
                reasons.append("色調: " + sharedColors.sorted().prefix(2).joined(separator: "・"))
            }
            if !candidate.artist.isEmpty && candidate.artist == target.artist {
                reasons.append("同じ作者")
            }
            if reasons.isEmpty {
                reasons.append("視覚特徴の類似")
            }
            results.append(ArtworkSearchResult(artwork: candidate, score: similarity, matchReasons: reasons))
        }

        return results
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Text Search

    private func textSearch(query: String, in artworks: [Artwork]) -> [ArtworkSearchResult] {
        let terms = query
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !terms.isEmpty else { return [] }

        var results: [ArtworkSearchResult] = []
        for artwork in artworks {
            let fields: [(String, String, Double)] = [
                (artwork.title.lowercased(), "タイトル", 3.0),
                (artwork.artist.lowercased(), "作者", 2.5),
                (artwork.sourceSeries.lowercased(), "元作品", 2.5),
                (artwork.characters.joined(separator: " ").lowercased(), "キャラクター", 2.4),
                (artwork.tags.joined(separator: " ").lowercased(), "タグ", 2.2),
                (artwork.sourceLinks.map { "\($0.platformName) \($0.urlString)" }.joined(separator: " ").lowercased(), "リンク", 1.2),
                (artwork.note.lowercased(), "メモ", 1.0)
            ]

            var totalScore = 0.0
            var matchedAllTerms = true
            var reasons: Set<String> = []

            for term in terms {
                var termBest = 0.0
                for (text, label, weight) in fields {
                    if text.contains(term) {
                        let bonus = (text == term) ? 1.4 : 1.0
                        termBest = max(termBest, weight * bonus)
                        reasons.insert(label)
                    }
                }
                if termBest == 0 {
                    matchedAllTerms = false
                    break
                }
                totalScore += termBest
            }

            if matchedAllTerms {
                results.append(ArtworkSearchResult(
                    artwork: artwork,
                    score: totalScore,
                    matchReasons: reasons.sorted()
                ))
            }
        }

        return results.sorted { $0.score > $1.score }
    }

    // MARK: - Lightweight On-Device AI Search

    private func aiSearch(query: String, in artworks: [Artwork]) -> [ArtworkSearchResult] {
        let queryTokens = tokenize(query)
        let expandedTokens = expandTokensWithEmbeddingsAndBridge(query: query, tokens: queryTokens)

        let jaSentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .japanese)
        let enSentenceEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
        let jaWordEmbedding = NLEmbedding.wordEmbedding(for: .japanese)
        let enWordEmbedding = NLEmbedding.wordEmbedding(for: .english)

        var results: [ArtworkSearchResult] = []

        for artwork in artworks {
            var score = 0.0
            var reasons: [String] = []

            let metaText = [
                artwork.title,
                artwork.artist,
                artwork.sourceSeries,
                artwork.characters.joined(separator: " "),
                artwork.tags.joined(separator: " "),
                artwork.note
            ].filter { !$0.isEmpty }.joined(separator: " ")

            let metaLower = metaText.lowercased()
            let visualLabels = artwork.visualAnalysis?.labels ?? []
            let colorTags = artwork.visualAnalysis?.colorTags ?? []

            // 1. Direct & expanded lexical matching across metadata, Vision labels, and color tags
            var directHits = 0
            var visualHits: [String] = []
            var colorHits: [String] = []

            for token in expandedTokens {
                let weight = token.weight
                if metaLower.contains(token.term) {
                    score += 1.6 * weight
                    directHits += 1
                }
                for label in visualLabels where label == token.term || (token.term.count >= 2 && (label.contains(token.term) || token.term.contains(label))) {
                    score += 1.4 * weight
                    if visualHits.count < 2 && !visualHits.contains(label) {
                        visualHits.append(label)
                    }
                }
                for color in colorTags where color.lowercased() == token.term || (token.term.count >= 2 && color.lowercased().contains(token.term)) {
                    score += 1.5 * weight
                    if !colorHits.contains(color) {
                        colorHits.append(color)
                    }
                }
            }

            // 2. Sentence embedding semantic similarity against artwork metadata
            if !metaText.isEmpty {
                let docTokens = tokenize(metaText)
                var bestSemantic = 0.0

                if let jaSent = jaSentenceEmbedding,
                   containsJapanese(query),
                   containsJapanese(metaText),
                   jaSent.contains(query),
                   jaSent.contains(metaText) {
                    let dist = jaSent.distance(between: query, and: metaText)
                    bestSemantic = max(bestSemantic, max(0.0, 1.0 - dist / 1.5))
                }
                if let enSent = enSentenceEmbedding,
                   let enWord = enWordEmbedding {
                    let enQueryText = queryTokens.filter { isEnglishVocabularyWord($0, embedding: enWord) }.joined(separator: " ")
                    let enMetaText = docTokens.filter { isEnglishVocabularyWord($0, embedding: enWord) }.joined(separator: " ")
                    if !enQueryText.isEmpty,
                       !enMetaText.isEmpty,
                       enSent.contains(enQueryText),
                       enSent.contains(enMetaText) {
                        let dist = enSent.distance(between: enQueryText, and: enMetaText)
                        bestSemantic = max(bestSemantic, max(0.0, 1.0 - dist / 1.5))
                    }
                }

                // Word-level pairwise embedding similarity for short queries / tags
                for qTok in queryTokens {
                    for dTok in docTokens {
                        if let jaWord = jaWordEmbedding, jaWord.contains(qTok), jaWord.contains(dTok) {
                            let d = jaWord.distance(between: qTok, and: dTok)
                            if d < 0.95 {
                                bestSemantic = max(bestSemantic, 1.0 - d)
                            }
                        }
                        if let enWord = enWordEmbedding, enWord.contains(qTok), enWord.contains(dTok) {
                            let d = enWord.distance(between: qTok, and: dTok)
                            if d < 0.95 {
                                bestSemantic = max(bestSemantic, 1.0 - d)
                            }
                        }
                    }
                }

                if bestSemantic > 0.42 {
                    score += bestSemantic * 2.2
                    if directHits == 0 {
                        reasons.append("意味の近いメタデータ")
                    }
                }
            }

            // 3. Tone & atmosphere heuristics from measured brightness/saturation
            if let analysis = artwork.visualAnalysis {
                let qLower = query.lowercased()
                if (qLower.contains("暗") || qLower.contains("ダーク") || qLower.contains("夜")) &&
                    analysis.averageBrightness < 0.42 {
                    score += 0.9 * (1.0 - analysis.averageBrightness)
                }
                if (qLower.contains("明") || qLower.contains("透明感")) &&
                    analysis.averageBrightness > 0.62 {
                    score += 0.9 * analysis.averageBrightness
                }
                if (qLower.contains("淡い") || qLower.contains("パステル")) &&
                    analysis.averageSaturation < 0.35 && analysis.averageBrightness > 0.55 {
                    score += 0.95
                }
            }

            if directHits > 0 {
                reasons.append("メタデータ一致")
            }
            if !colorHits.isEmpty {
                reasons.append("色調: " + colorHits.joined(separator: "・"))
            }
            if !visualHits.isEmpty {
                reasons.append("画像認識: " + visualHits.joined(separator: ", "))
            }

            if score >= 0.55 {
                results.append(ArtworkSearchResult(
                    artwork: artwork,
                    score: score,
                    matchReasons: reasons
                ))
            }
        }

        return results.sorted { $0.score > $1.score }
    }

    private func containsJapanese(_ text: String) -> Bool {
        text.range(of: #"[\p{Hiragana}\p{Katakana}\p{Han}]"#, options: .regularExpression) != nil
    }

    private func isEnglishVocabularyWord(_ token: String, embedding: NLEmbedding) -> Bool {
        token.count >= 2 && token.allSatisfy(\.isASCII) && embedding.contains(token)
    }

    private func tokenize(_ text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var tokens: [String] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if token.count >= 1 {
                tokens.append(token)
            }
            return true
        }
        if tokens.isEmpty {
            return text.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        }
        return Array(Set(tokens))
    }

    private struct WeightedTerm {
        let term: String
        let weight: Double
    }

    private func expandTokensWithEmbeddingsAndBridge(query: String, tokens: [String]) -> [WeightedTerm] {
        var weights: [String: Double] = [:]
        let lowerQuery = query.lowercased()
        weights[lowerQuery] = 1.2

        for token in tokens {
            weights[token] = max(weights[token] ?? 0, 1.0)
        }

        // Concept bridge expansion (Japanese <-> English Vision labels + colors)
        // Avoid substring matching on short (1-2 char) terms so proper nouns like "海野" don't trigger "海".
        for entry in Self.conceptBridge {
            let matchesEntry: (String) -> Bool = { raw in
                let key = raw.lowercased()
                if tokens.contains(key) || lowerQuery == key {
                    return true
                }
                return key.count >= 3 && lowerQuery.contains(key)
            }
            if entry.ja.contains(where: matchesEntry) || entry.en.contains(where: matchesEntry) {
                for term in entry.ja + entry.en {
                    let key = term.lowercased()
                    weights[key] = max(weights[key] ?? 0, 0.72)
                }
            }
        }

        // Apple NaturalLanguage word embedding neighbors
        let embeddings = [
            NLEmbedding.wordEmbedding(for: .japanese),
            NLEmbedding.wordEmbedding(for: .english)
        ].compactMap { $0 }

        for token in tokens {
            for embedding in embeddings where embedding.contains(token) {
                let neighbors = embedding.neighbors(for: token, maximumCount: 4, distanceType: .cosine)
                for (neighbor, distance) in neighbors where distance < 0.72 {
                    let key = neighbor.lowercased()
                    let w = max(0.35, 0.85 - distance)
                    weights[key] = max(weights[key] ?? 0, w)
                }
            }
        }

        return weights.map { WeightedTerm(term: $0.key, weight: $0.value) }
    }
}
