package app.kadr.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.layer.GraphicsLayer
import androidx.compose.ui.graphics.layer.drawLayer
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.unit.dp

/** Vertical coordinates keep lighting identical on narrow circles and wide capsules. */
internal fun islandRimBrush(surface: Color, height: Float = Float.POSITIVE_INFINITY): Brush = Brush.verticalGradient(listOf(
    lerp(Color.White, surface, .04f).copy(alpha = .20f),
    lerp(Color.White, surface, .04f).copy(alpha = .035f),
    lerp(Color.Black, surface, .04f).copy(alpha = .20f),
    lerp(Color.White, surface, .04f).copy(alpha = .075f)), endY = height)

@Composable internal fun islandRim(surface: Color = MaterialTheme.colorScheme.surfaceContainerHigh): BorderStroke =
    BorderStroke(.9.dp, islandRimBrush(surface))

/** Raised-cosine opacity has zero slope at both ends, including the fully clear edge. */
private fun edgeStops(top: Boolean, color: Color, strength: Float = .94f): Array<Pair<Float, Color>> = Array(65) { index ->
    val t = index / 64f
    val u = if (top) 1f - t else t
    val opacity = .5f - .5f * kotlin.math.cos(u * kotlin.math.PI.toFloat())
    t to color.copy(alpha = strength * opacity)
}

@Composable internal fun TopIslandShade(modifier: Modifier = Modifier, color: Color = MaterialTheme.colorScheme.background) {
    val extent = WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + 54.dp
    Box(modifier.fillMaxWidth().wrapContentHeight(align = Alignment.Top, unbounded = true).height(extent).drawWithCache {
        val gradient = Brush.verticalGradient(*edgeStops(true, color), endY = size.height)
        onDrawBehind { drawRect(gradient) }
    })
}

/** Reuse the original GPU backdrop, including its crop, blur, color transition and scroll. */
@Composable internal fun LiveProfileTopShade(layer: GraphicsLayer, background: Color, scrollY: () -> Float) {
    val extent = WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + 54.dp
    Box(Modifier.fillMaxWidth().height(extent).graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithCache {
        val mask = Brush.verticalGradient(*edgeStops(true, Color.Black), endY = size.height)
        onDrawBehind {
            drawRect(background)
            translate(top = scrollY()) { drawLayer(layer) }
            drawRect(mask, blendMode = BlendMode.DstIn)
        }
    })
}

@Composable internal fun BottomIslandShade(modifier: Modifier = Modifier, controlHeight: androidx.compose.ui.unit.Dp = 70.dp, color: Color = MaterialTheme.colorScheme.background, preserveUnderlay: Boolean = false) {
    val extent = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding() + controlHeight
    Box(modifier.fillMaxWidth().height(extent).drawWithCache {
        val gradient = Brush.verticalGradient(*edgeStops(false, if (preserveUnderlay) Color.Black else color, if (preserveUnderlay) .78f else .94f), endY = size.height)
        onDrawBehind { drawRect(gradient) }
    })
}

internal fun Modifier.composerShade(color: Color): Modifier = drawWithCache {
    val gradient = Brush.verticalGradient(*edgeStops(false, color), startY = 12.dp.toPx(), endY = size.height)
    onDrawBehind { drawRect(gradient, topLeft = Offset(0f, 12.dp.toPx()), size = androidx.compose.ui.geometry.Size(size.width, (size.height - 12.dp.toPx()).coerceAtLeast(0f))) }
}
