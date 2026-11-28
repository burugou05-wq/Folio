package io.github.burugou05.folio.data

import io.github.burugou05.folio.model.Artwork
import io.github.burugou05.folio.model.ArtworkSearchResult
import io.github.burugou05.folio.model.LocalVisualAnalysis
import io.github.burugou05.folio.model.SearchMode

class SemanticSearchEngine {

    private data class ConceptEntry(val ja: List<String>, val en: List<String>)

    private val conceptBridge = listOf(
        ConceptEntry(listOf("夜", "夜空", "夜景", "深夜", "星空", "月夜"), listOf("night", "nightsky", "starry", "moon", "dark", "sky", "outdoor")),
        ConceptEntry(listOf("空", "青空", "雲", "夕焼け", "夕暮れ"), listOf("sky", "cloud", "clouds", "sunset", "sunrise", "outdoor", "blue")),
        ConceptEntry(listOf("海", "水", "水中", "水面", "浜辺", "夏"), listOf("sea", "ocean", "water", "beach", "wave", "coast", "blue", "水色")),
        ConceptEntry(listOf("森", "木", "自然", "森林", "植物", "花", "桜"), listOf("forest", "tree", "trees", "plant", "flower", "blossom", "leaf", "nature", "green", "緑")),
        ConceptEntry(listOf("街", "都市", "建物", "背景", "室内", "部屋"), listOf("city", "building", "architecture", "street", "room", "interior", "urban")),
        ConceptEntry(listOf("人物", "女の子", "男の子", "キャラクター", "顔", "ポートレート", "立ち絵"), listOf("person", "portrait", "face", "human", "girl", "boy", "character", "people")),
        ConceptEntry(listOf("猫", "ねこ", "動物", "犬", "鳥"), listOf("cat", "feline", "animal", "dog", "bird", "pet", "wildlife")),
        ConceptEntry(listOf("食べ物", "料理", "スイーツ", "お菓子", "カフェ"), listOf("food", "dish", "dessert", "cake", "drink", "coffee", "fruit")),
        ConceptEntry(listOf("モノクロ", "白黒", "線画", "ラフ", "スケッチ"), listOf("monochrome", "sketch", "drawing", "illustration", "art", "black", "white", "モノクロ")),
        ConceptEntry(listOf("イラスト", "絵", "アート", "絵画"), listOf("illustration", "art", "painting", "drawing", "anime", "cartoon")),
        ConceptEntry(listOf("赤", "紅", "炎", "朱"), listOf("red", "crimson", "fire", "flame", "赤", "暖色")),
        ConceptEntry(listOf("青", "蒼", "藍", "紺"), listOf("blue", "azure", "indigo", "cyan", "青", "水色", "寒色")),
        ConceptEntry(listOf("緑", "翠", "みどり"), listOf("green", "emerald", "forest", "緑")),
        ConceptEntry(listOf("黄", "金", "光"), listOf("yellow", "gold", "bright", "light", "黄", "明るい")),
        ConceptEntry(listOf("紫", "バイオレット"), listOf("purple", "violet", "lavender", "紫")),
        ConceptEntry(listOf("ピンク", "桃", "桜色"), listOf("pink", "rose", "sakura", "桃")),
        ConceptEntry(listOf("暗い", "ダーク", "闇", "影"), listOf("dark", "shadow", "night", "暗い", "夜")),
        ConceptEntry(listOf("明るい", "爽やか", "透明感"), listOf("bright", "light", "clear", "vivid", "明るい", "鮮やか")),
        ConceptEntry(listOf("ファンタジー", "魔法", "剣"), listOf("fantasy", "magic", "sword", "costume", "castle", "dragon")),
        ConceptEntry(listOf("sf", "メカ", "ロボット", "サイバー", "未来"), listOf("robot", "machine", "cyber", "futuristic", "technology", "vehicle"))
    )

    fun search(
        query: String,
        artworks: List<Artwork>,
        analysisCache: Map<String, LocalVisualAnalysis>,
        mode: SearchMode
    ): List<ArtworkSearchResult> {
        val trimmed = query.trim()
        if (trimmed.isEmpty()) {
            return artworks.map { ArtworkSearchResult(artwork = it) }
        }
        return when (mode) {
            SearchMode.TEXT -> textSearch(trimmed, artworks)
            SearchMode.AI -> aiSearch(trimmed, artworks, analysisCache)
        }
    }

    fun findVisuallySimilar(
        target: Artwork,
        artworks: List<Artwork>,
        analysisCache: Map<String, LocalVisualAnalysis>,
        limit: Int = 24
    ): List<ArtworkSearchResult> {
        val targetAnalysis = analysisCache[target.id] ?: return emptyList()
        val targetVec = targetAnalysis.featureVector
        if (targetVec.isEmpty()) return emptyList()

        return artworks
            .asSequence()
            .filter { it.id != target.id }
            .mapNotNull { candidate ->
                val cAnalysis = analysisCache[candidate.id] ?: return@mapNotNull null
                val similarity = VisualAnalyzer.cosineSimilarity(targetVec, cAnalysis.featureVector)
                val reasons = mutableListOf<String>()
                val sharedColors = targetAnalysis.colorTags.toSet().intersect(cAnalysis.colorTags.toSet())
                if (sharedColors.isNotEmpty()) {
                    reasons += "色調: " + sharedColors.sorted().take(2).joinToString("・")
                }
                if (candidate.artist.isNotEmpty() && candidate.artist == target.artist) {
                    reasons += "同じ作者"
                }
                if (reasons.isEmpty()) {
                    reasons += "視覚特徴の類似"
                }
                ArtworkSearchResult(artwork = candidate, score = similarity, matchReasons = reasons)
            }
            .sortedByDescending { it.score }
            .take(limit)
            .toList()
    }

    private fun textSearch(query: String, artworks: List<Artwork>): List<ArtworkSearchResult> {
        val terms = query.lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (terms.isEmpty()) return emptyList()

        val results = mutableListOf<ArtworkSearchResult>()
        for (artwork in artworks) {
            val fields = listOf(
                Triple(artwork.title.lowercase(), "タイトル", 3.0),
                Triple(artwork.artist.lowercase(), "作者", 2.5),
                Triple(artwork.sourceSeries.lowercase(), "元作品", 2.5),
                Triple(artwork.characters.joinToString(" ").lowercase(), "キャラクター", 2.4),
                Triple(artwork.tags.joinToString(" ").lowercase(), "タグ", 2.2),
                Triple(artwork.sourceLinks.joinToString(" ") { "${it.platformName} ${it.urlString}" }.lowercase(), "リンク", 1.2),
                Triple(artwork.note.lowercase(), "メモ", 1.0)
            )

            var totalScore = 0.0
            var matchedAll = true
            val reasons = linkedSetOf<String>()

            for (term in terms) {
                var termBest = 0.0
                for ((text, label, weight) in fields) {
                    if (text.contains(term)) {
                        val bonus = if (text == term) 1.4 else 1.0
                        termBest = maxOf(termBest, weight * bonus)
                        reasons += label
                    }
                }
                if (termBest == 0.0) {
                    matchedAll = false
                    break
                }
                totalScore += termBest
            }

            if (matchedAll) {
                results += ArtworkSearchResult(
                    artwork = artwork,
                    score = totalScore,
                    matchReasons = reasons.sorted()
                )
            }
        }
        return results.sortedByDescending { it.score }
    }

    private fun aiSearch(
        query: String,
        artworks: List<Artwork>,
        analysisCache: Map<String, LocalVisualAnalysis>
    ): List<ArtworkSearchResult> {
        val expanded = expandTokens(query)
        val results = mutableListOf<ArtworkSearchResult>()

        for (artwork in artworks) {
            var score = 0.0
            val reasons = mutableListOf<String>()

            val metaLower = listOf(
                artwork.title,
                artwork.artist,
                artwork.sourceSeries,
                artwork.characters.joinToString(" "),
                artwork.tags.joinToString(" "),
                artwork.note
            ).filter { it.isNotEmpty() }.joinToString(" ").lowercase()

            val analysis = analysisCache[artwork.id]
            val labels = analysis?.labels.orEmpty()
            val colorTags = analysis?.colorTags.orEmpty()

            var directHits = 0
            val visualHits = mutableListOf<String>()
            val colorHits = mutableListOf<String>()

            for ((term, weight) in expanded) {
                if (metaLower.contains(term)) {
                    score += 1.6 * weight
                    directHits += 1
                }
                for (label in labels) {
                    if (label.contains(term) || term.contains(label)) {
                        score += 1.4 * weight
                        if (visualHits.size < 2 && label !in visualHits) visualHits += label
                    }
                }
                for (color in colorTags) {
                    val lowerColor = color.lowercase()
                    if (lowerColor == term || lowerColor.contains(term)) {
                        score += 1.5 * weight
                        if (color !in colorHits) colorHits += color
                    }
                }
            }

            if (directHits > 0) reasons += "メタデータ一致"
            if (colorHits.isNotEmpty()) reasons += "色調: " + colorHits.joinToString("・")
            if (visualHits.isNotEmpty()) reasons += "画像認識: " + visualHits.joinToString(", ")

            if (score >= 0.55) {
                results += ArtworkSearchResult(artwork = artwork, score = score, matchReasons = reasons)
            }
        }
        return results.sortedByDescending { it.score }
    }

    private fun expandTokens(query: String): Map<String, Double> {
        val weights = mutableMapOf<String, Double>()
        val lowerQuery = query.lowercase()
        weights[lowerQuery] = 1.2

        val tokens = lowerQuery
            .split(Regex("[\\s、。・,./]+"))
            .filter { it.isNotEmpty() }
            .distinct()

        for (token in tokens) {
            weights[token] = maxOf(weights[token] ?: 0.0, 1.0)
        }

        for (entry in conceptBridge) {
            val matched = entry.ja.any { t ->
                lowerQuery.contains(t) || tokens.any { tok -> tok.contains(t) || t.contains(tok) }
            } || entry.en.any { t ->
                lowerQuery.contains(t) || tokens.contains(t)
            }
            if (matched) {
                for (term in entry.ja + entry.en) {
                    val key = term.lowercase()
                    weights[key] = maxOf(weights[key] ?: 0.0, 0.72)
                }
            }
        }
        return weights
    }
}
