package app.kadr.android.ui

import android.animation.ValueAnimator
import androidx.compose.animation.core.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.kadr.android.L
import kotlin.math.sin

@Composable internal fun FounderAura(modifier:Modifier=Modifier) {
    val lifecycle by LocalLifecycleOwner.current.lifecycle.currentStateFlow.collectAsState()
    val moving=lifecycle==Lifecycle.State.RESUMED&&ValueAnimator.areAnimatorsEnabled()
    val progress:State<Float> = if(moving) {
        rememberInfiniteTransition(label="founder").animateFloat(0f,1f,infiniteRepeatable(tween(16000,easing=LinearEasing)),label="particles")
    }else remember{mutableFloatStateOf(0f)}
    val gold=Color(0xFFFFD18A)
    val glow=remember{Brush.radialGradient(listOf(gold.copy(alpha=.13f),Color.Transparent))}
    Canvas(modifier){
        drawRect(glow)
        if(moving)for(i in 0 until 18){
            val phase=(progress.value+i/18f)%1f
            val x=(((i*.618034f)%1f)*.88f+.06f)*size.width+sin(phase*6.28f+i)*8.dp.toPx()
            val y=size.height*(.94f-phase*.7f)
            drawCircle(gold.copy(alpha=(sin(phase*3.14159f)*.65f).coerceIn(0f,1f)),(1+i%3*.35f).dp.toPx(),Offset(x,y))
        }
    }
}
@Composable internal fun FounderBadge() {
    Surface(color=Color(0xFFFFD18A).copy(alpha=.10f),contentColor=Color(0xFFFFD18A),shape=MaterialTheme.shapes.extraLarge) {
        Row(Modifier.padding(horizontal=12.dp,vertical=6.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)) {
            Icon(Icons.Outlined.Star,null,Modifier.size(16.dp));Text(L("Засновник Кадру"),style=MaterialTheme.typography.labelLarge)
        }
    }
}
