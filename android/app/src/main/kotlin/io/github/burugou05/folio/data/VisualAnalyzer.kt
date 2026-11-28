package io.github.burugou05.folio.data

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.label.ImageLabeling
import com.google.mlkit.vision.label.defaults.ImageLabelerOptions
import io.github.burugou05.folio.model.FolioDateUtils
import io.github.burugou05.folio.model.LocalVisualAnalysis
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

data class ColorProfile(
    val tags: List<String>,
    val brightness: Double,
    val saturation: Double
)

object VisualAnalyzer {

    suspend fun analyzeImage(file: File): LocalVisualAnalysis? = withContext(Dispatchers.Default) {
        if (!file.exists()) return@withContext null
        val bitmap = decodeDownsampledBitmap(file, maxSize = 512) ?: return@withContext null
        try {
            val colorProfile = extractColorProfile(bitmap)
            val featureVector = extractSpatialFeatureVector(bitmap)
            val mlkitLabels = runCatching { detectLabels(bitmap) }.getOrDefault(emptyList())

            LocalVisualAnalysis(
                labels = mlkitLabels,
                colorTags = colorProfile.tags,
                averageBrightness = colorProfile.brightness,
                averageSaturation = colorProfile.saturation,
                featureVector = featureVector,
                analyzedAt = FolioDateUtils.nowIso()
            )
        } finally {
            bitmap.recycle()
        }
    }

    fun cosineSimilarity(lhs: List<Float>, rhs: List<Float>): Double {
        if (lhs.isEmpty() || lhs.size != rhs.size) return 0.0
        var dot = 0.0
        var normA = 0.0
        var normB = 0.0
        for (i in lhs.indices) {
            val a = lhs[i].toDouble()
            val b = rhs[i].toDouble()
            dot += a * b
            normA += a * a
            normB += b * b
        }
        val denom = sqrt(normA) * sqrt(normB)
        return if (denom > 1e-8) (dot / denom).coerceIn(0.0, 1.0) else 0.0
    }

    /**
     * Exact parity with macOS VisualIndexer.extractColorProfile HSV bucketing and Japanese tags.
     */
    fun extractColorProfile(bitmap: Bitmap): ColorProfile {
        val size = 24
        val scaled = Bitmap.createScaledBitmap(bitmap, size, size, true)
        val pixels = IntArray(size * size)
        scaled.getPixels(pixels, 0, size, 0, 0, size, size)
        if (scaled !== bitmap) scaled.recycle()

        var totalBrightness = 0.0
        var totalSaturation = 0.0
        var count = 0

        val hueBuckets = mutableMapOf<String, Int>()
        var neutralDark = 0
        var neutralMid = 0
        var neutralLight = 0

        for (px in pixels) {
            val a = Color.alpha(px) / 255.0
            if (a < 0.15) continue

            val r = Color.red(px) / 255.0
            val g = Color.green(px) / 255.0
            val b = Color.blue(px) / 255.0

            val maxC = max(r, max(g, b))
            val minC = min(r, min(g, b))
            val delta = maxC - minC

            val brightness = maxC
            val saturation = if (maxC > 0.0) delta / maxC else 0.0

            totalBrightness += brightness
            totalSaturation += saturation
            count += 1

            if (saturation < 0.14) {
                when {
                    brightness < 0.25 -> neutralDark += 1
                    brightness > 0.80 -> neutralLight += 1
                    else -> neutralMid += 1
                }
            } else if (delta > 0.0) {
                var hue = when (maxC) {
                    r -> ((g - b) / delta) % 6.0
                    g -> (b - r) / delta + 2.0
                    else -> (r - g) / delta + 4.0
                }
                hue *= 60.0
                if (hue < 0.0) hue += 360.0
                val colorName = bucketName(hue)
                hueBuckets[colorName] = (hueBuckets[colorName] ?: 0) + 1
            }
        }

        if (count == 0) {
            return ColorProfile(tags = emptyList(), brightness = 0.5, saturation = 0.5)
        }

        val avgBrightness = totalBrightness / count
        val avgSaturation = totalSaturation / count
        val tags = LinkedHashSet<String>()

        hueBuckets.entries
            .sortedByDescending { it.value }
            .take(2)
            .forEach { (name, hits) ->
                if (hits.toDouble() / count >= 0.10) {
                    tags += name
                }
            }

        val neutralRatio = (neutralDark + neutralMid + neutralLight).toDouble() / count
        if (avgSaturation < 0.15 && neutralRatio > 0.72) {
            tags += "モノクロ"
        }
        if (avgBrightness < 0.34) {
            tags += "暗い"
            tags += "夜"
        } else if (avgBrightness > 0.75) {
            tags += "明るい"
        }

        if (avgSaturation > 0.55) {
            tags += "鮮やか"
        } else if (avgSaturation < 0.25) {
            tags += "淡い"
        }

        val warmCount = (hueBuckets["赤"] ?: 0) + (hueBuckets["橙"] ?: 0) + (hueBuckets["黄"] ?: 0) + (hueBuckets["桃"] ?: 0)
        val coolCount = (hueBuckets["青"] ?: 0) + (hueBuckets["水色"] ?: 0) + (hueBuckets["紫"] ?: 0)
        if (warmCount > coolCount * 2 && warmCount.toDouble() / count > 0.18) {
            tags += "暖色"
        } else if (coolCount > warmCount * 2 && coolCount.toDouble() / count > 0.18) {
            tags += "寒色"
        }

        return ColorProfile(tags = tags.toList(), brightness = avgBrightness, saturation = avgSaturation)
    }

    /**
     * Compact 8x8 spatial RGB + luminance descriptor (192 dims) for offline visual similarity.
     */
    fun extractSpatialFeatureVector(bitmap: Bitmap): List<Float> {
        val size = 8
        val scaled = Bitmap.createScaledBitmap(bitmap, size, size, true)
        val pixels = IntArray(size * size)
        scaled.getPixels(pixels, 0, size, 0, 0, size, size)
        if (scaled !== bitmap) scaled.recycle()

        val raw = FloatArray(size * size * 3)
        var normSq = 0.0
        for (i in pixels.indices) {
            val px = pixels[i]
            val r = Color.red(px) / 255f
            val g = Color.green(px) / 255f
            val b = Color.blue(px) / 255f
            raw[i * 3] = r
            raw[i * 3 + 1] = g
            raw[i * 3 + 2] = b
            normSq += (r * r + g * g + b * b)
        }
        val norm = sqrt(normSq).toFloat().coerceAtLeast(1e-6f)
        return raw.map { it / norm }
    }

    private suspend fun detectLabels(bitmap: Bitmap): List<String> = suspendCancellableCoroutine { cont ->
        val options = ImageLabelerOptions.Builder()
            .setConfidenceThreshold(0.45f)
            .build()
        val labeler = ImageLabeling.getClient(options)
        val image = InputImage.fromBitmap(bitmap, 0)
        labeler.process(image)
            .addOnSuccessListener { labels ->
                val result = labels
                    .sortedByDescending { it.confidence }
                    .take(12)
                    .map { it.text.lowercase() }
                labeler.close()
                if (cont.isActive) cont.resume(result)
            }
            .addOnFailureListener {
                labeler.close()
                if (cont.isActive) cont.resume(emptyList())
            }
    }

    private fun decodeDownsampledBitmap(file: File, maxSize: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        val w = bounds.outWidth
        val h = bounds.outHeight
        if (w <= 0 || h <= 0) return null

        var inSampleSize = 1
        while (w / inSampleSize > maxSize * 2 || h / inSampleSize > maxSize * 2) {
            inSampleSize *= 2
        }
        val opts = BitmapFactory.Options().apply { this.inSampleSize = inSampleSize }
        return BitmapFactory.decodeFile(file.absolutePath, opts)
    }

    private fun bucketName(hue: Double): String = when {
        hue < 18.0 || hue >= 342.0 -> "赤"
        hue < 44.0 -> "橙"
        hue < 72.0 -> "黄"
        hue < 162.0 -> "緑"
        hue < 202.0 -> "水色"
        hue < 255.0 -> "青"
        hue < 300.0 -> "紫"
        else -> "桃"
    }
}
