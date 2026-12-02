package app.kadr.android.data

import java.time.*
import kotlin.math.*

data class StatisticsDay(val date:LocalDate,val watched:Int,val published:Int)
data class StatisticsSnapshot(val points:List<StatisticsDay>,val previousWatched:Int,val previousPublished:Int,val legacy:Boolean) {
    val watched get()=points.sumOf{it.watched}
    val published get()=points.sumOf{it.published}
    val activeDays get()=points.count{it.watched>0||it.published>0}
    val intensity get()=if(watched+published==0)0f else (ln1p(watched+published*5.0)/ln1p(points.size*12.0)).coerceIn(0.0,1.0).toFloat()
    companion object {
        fun make(state:AppState,id:String?,days:Int,today:LocalDate=LocalDate.now()):StatisticsSnapshot {
            val own=id!=null&&id==state.activeID
            val studio=if(own)state.studio else Studio()
            val daily=studio.dailyWatchedPosts.orEmpty().mapValues{it.value.toMutableSet()}.toMutableMap()
            var legacy=false
            for(watch in studio.watches.values){
                if(watch.updatedAt+978307200>System.currentTimeMillis()/1000.0)continue
                val day=Instant.ofEpochMilli(((watch.updatedAt+978307200)*1000).toLong()).atZone(ZoneId.systemDefault()).toLocalDate().toString()
                if(watch.postID !in daily[day].orEmpty()){legacy=true;daily.getOrPut(day){mutableSetOf()}.add(watch.postID)}
            }
            val posts=state.posts.filter{it.authorID==id&&!it.isDraft&&(own||!it.options.onlyMe)&&(!state.cloudMode||it.id in state.serverPostIDs)}.filter{it.createdAt+978307200<=System.currentTimeMillis()/1000.0}
                .groupingBy{Instant.ofEpochMilli(((it.createdAt+978307200)*1000).toLong()).atZone(ZoneId.systemDefault()).toLocalDate()}.eachCount()
            fun point(date:LocalDate)=StatisticsDay(date,daily[date.toString()]?.size ?: 0,posts[date] ?: 0)
            val points=(days-1 downTo 0).map{point(today.minusDays(it.toLong()))}
            val previous=(days*2-1 downTo days).map{point(today.minusDays(it.toLong()))}
            return StatisticsSnapshot(points,previous.sumOf{it.watched},previous.sumOf{it.published},legacy)
        }
        fun ticks(maximum:Int):List<Int> {
            val raw=max(1.0,maximum/4.0);val magnitude=10.0.pow(floor(log10(raw)));val ratio=raw/magnitude
            val step=max(1,((if(ratio<=1)1 else if(ratio<=2)2 else if(ratio<=5)5 else 10)*magnitude).toInt())
            val ceiling=max(step,ceil(maximum.toDouble()/step).toInt()*step)
            return (0..ceiling step step).toList()
        }
    }
}
