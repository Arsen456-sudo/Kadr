@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.*

@Composable fun StatisticsScreen(vm:KadrViewModel,state:AppState,id:String?,back:()->Unit) {
    var days by rememberSaveable{mutableIntStateOf(7)}
    var metric by rememberSaveable{mutableIntStateOf(0)}
    var selected by rememberSaveable{mutableIntStateOf(-1)}
    val snapshot=remember(state,id,days){StatisticsSnapshot.make(state,id,days)}
    val intensity by animateFloatAsState(snapshot.intensity,MaterialTheme.motionScheme.defaultEffectsSpec(),label="statistics-fill")
    val start by animateColorAsState(lerp(Color(0xff18243b),Color(0xff633b96),snapshot.intensity),MaterialTheme.motionScheme.defaultEffectsSpec(),label="statistics-color")
    val end by animateColorAsState(lerp(Color(0xff101722),Color(0xff124d59),snapshot.intensity),MaterialTheme.motionScheme.defaultEffectsSpec(),label="statistics-end")
    val now=if(metric==0)snapshot.watched else snapshot.published
    val previous=if(metric==0)snapshot.previousWatched else snapshot.previousPublished
    val comparison=if(previous==0){if(now==0)L("Поки без активності") else L("Є активність після тихого періоду")}else java.text.NumberFormat.getPercentInstance().apply{maximumFractionDigits=0}.format((now-previous).toDouble()/previous)
    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(start,end)))) {
        Canvas(Modifier.matchParentSize()) { if(intensity>0f){val y=size.height*(1f-intensity*.7f);drawRect(Brush.verticalGradient(listOf(Color.Transparent,Color(0xffc3579f).copy(alpha=.7f)),startY=y,endY=size.height),topLeft=Offset(0f,y),size=Size(size.width,size.height-y))} }
        FloatingPage(L("Статистика"),back,background=Color.Transparent){padding->LazyColumn(contentPadding=padding,verticalArrangement=Arrangement.spacedBy(18.dp)){
            item{Text(state.profiles.find{it.id==id}?.let{"@"+it.handle} ?: L("Моя статистика"),style=MaterialTheme.typography.headlineMedium)}
            item{Choices(listOf(L("7 днів"),L("30 днів"),L("90 днів")),listOf(7,30,90).indexOf(days),{days=listOf(7,30,90)[it];selected=-1},Modifier.fillMaxWidth())}
            item{Text(if(snapshot.intensity==0f)L("Спокійний початок") else if(snapshot.intensity<.35f)L("Поступово набираєш ритм") else if(snapshot.intensity<.7f)L("Активний період") else L("Наповнено енергією"),style=MaterialTheme.typography.titleLarge)}
            item{Row(horizontalArrangement=Arrangement.spacedBy(10.dp)){StatMetric(L("Перегляди"),snapshot.watched,Modifier.weight(1f));StatMetric(L("Публікації"),snapshot.published,Modifier.weight(1f))}}
            item{Choices(listOf(L("Перегляди"),L("Публікації")),metric,{metric=it},Modifier.fillMaxWidth());Text(comparison,Modifier.padding(top=10.dp),style=MaterialTheme.typography.bodyMedium)}
            item{
                val values=snapshot.points.map{if(metric==0)it.watched else it.published};val ticks=StatisticsSnapshot.ticks(values.maxOrNull() ?: 0);val maximum=ticks.last().coerceAtLeast(1)
                val barColor=MaterialTheme.colorScheme.primary;val activeColor=MaterialTheme.colorScheme.tertiary
                OutlinedCard(colors=CardDefaults.outlinedCardColors(containerColor=MaterialTheme.colorScheme.surfaceContainer.copy(alpha=.55f))){Column(Modifier.padding(16.dp),verticalArrangement=Arrangement.spacedBy(10.dp)){
                    Text(if(metric==0)L("Переглянуті матеріали за днями") else L("Публікації за днями"),style=MaterialTheme.typography.titleMedium)
                    Row(Modifier.height(220.dp)) {
                        Column(Modifier.width(32.dp).fillMaxHeight(),verticalArrangement=Arrangement.SpaceBetween){ticks.reversed().forEach{Text(java.text.NumberFormat.getIntegerInstance().format(it),style=MaterialTheme.typography.labelSmall)}}
                        Canvas(Modifier.weight(1f).fillMaxHeight().semantics{contentDescription=if(metric==0)L("Перегляди") else L("Публікації")}.pointerInput(values){detectTapGestures{position->selected=(position.x/size.width*values.size).toInt().coerceIn(values.indices)}}){
                            for(tick in ticks){val y=size.height*(1-tick.toFloat()/maximum);drawLine(Color.White.copy(alpha=.12f),Offset(0f,y),Offset(size.width,y),1.dp.toPx())}
                            val cell=size.width/values.size;val gap=min(5.dp.toPx(),cell*.24f)
                            values.forEachIndexed{index,value->val height=if(value==0)0f else size.height*value/maximum;if(height>0f)drawRoundRect(if(selected==index)activeColor else barColor,Offset(index*cell+gap*.5f,size.height-height),Size(max(1f,cell-gap),height),cornerRadius=androidx.compose.ui.geometry.CornerRadius(min(4.dp.toPx(),cell*.2f))) }
                        }
                    }
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){listOf(snapshot.points.first(),snapshot.points[snapshot.points.size/2],snapshot.points.last()).forEach{Text(it.date.format(DateTimeFormatter.ofPattern("d MMM",Locale.getDefault())),style=MaterialTheme.typography.labelSmall)}}
                    val day=snapshot.points.getOrNull(selected)
                    Text(day?.let{it.date.format(DateTimeFormatter.ofLocalizedDate(java.time.format.FormatStyle.MEDIUM))+" · "+java.text.NumberFormat.getIntegerInstance().format(if(metric==0)it.watched else it.published)} ?: L("Торкнися графіка, щоб побачити день і точне значення."))
                }}
            }
            item{Row(horizontalArrangement=Arrangement.spacedBy(10.dp)){StatMetric(L("Активних днів"),snapshot.activeDays,Modifier.weight(1f));StatMetric(L("Максимум за день"),snapshot.points.maxOfOrNull{if(metric==0)it.watched else it.published} ?: 0,Modifier.weight(1f))}}
            item{Text(L("Профіль зараз"),style=MaterialTheme.typography.titleLarge)}
            item{val posts=state.posts.filter{it.authorID==id&&!it.isDraft};Row(horizontalArrangement=Arrangement.spacedBy(10.dp)){StatMetric(L("Уподобання"),posts.sumOf{state.likes[it.id].orEmpty().size},Modifier.weight(1f));StatMetric(L("Підписники"),state.following.values.count{id in it},Modifier.weight(1f))}}
            item{Text(L("Поточні дані, завантажені на цей пристрій. Повна серверна аналітика охоплення ще не підключена."),style=MaterialTheme.typography.bodySmall)}
            if(snapshot.legacy)item{Text(L("Старі записи містять лише останній перегляд матеріалу, тому давні дні можуть бути неповними."),style=MaterialTheme.typography.bodySmall)}
        }}
    }
}
@Composable private fun StatMetric(title:String,value:Int,modifier:Modifier=Modifier){OutlinedCard(modifier,colors=CardDefaults.outlinedCardColors(containerColor=MaterialTheme.colorScheme.surfaceContainer.copy(alpha=.45f))){Column(Modifier.padding(16.dp)){Text(title,style=MaterialTheme.typography.labelLarge);Text(java.text.NumberFormat.getIntegerInstance().format(value),style=MaterialTheme.typography.headlineLarge)}}}
