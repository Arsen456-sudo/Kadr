@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.content.Context
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.kadr.android.data.Codec
import app.kadr.android.data.RemoteGovernance
import kotlinx.serialization.json.*
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.Serializable

@Serializable data class UpdateSection(val title:String,val detail:String)
@Serializable data class UpdateEntry(val version:String,val title:String,val summary:List<String>,val sections:List<UpdateSection>)
object AndroidUpdates {
    const val VERSION="0.1.14"
    private var cached:List<UpdateEntry>?=null
    fun entries(context:Context):List<UpdateEntry> = cached ?: runCatching{context.assets.open("Updates.json").bufferedReader(Charsets.UTF_8).use{Codec.decodeFromString<List<UpdateEntry>>(it.readText())}}.getOrDefault(emptyList()).also{cached=it}
}
@Composable fun UpdatesScreen(back:()->Unit) {
    val context=LocalContext.current
    val runtime by RemoteGovernance.runtime.collectAsState()
    val entries=remember(runtime){ val remote=runtime?.get("releases")?.let{runCatching{Codec.decodeFromString<List<UpdateEntry>>(it.toString())}.getOrNull()}.orEmpty();remote+AndroidUpdates.entries(context).filter{local->remote.none{it.version==local.version}} }
    FloatingPage(L("Оновлення"),back){padding->LazyColumn(contentPadding=padding,verticalArrangement=Arrangement.spacedBy(12.dp)){
        entries.forEach{entry->
            item(key=entry.version){Text(entry.version+" · "+L(entry.title),style=MaterialTheme.typography.headlineSmall)}
            items(entry.sections,key={entry.version+it.title}){section->OutlinedCard(Modifier.fillMaxWidth()){Column(Modifier.padding(18.dp),verticalArrangement=Arrangement.spacedBy(8.dp)){Text(L(section.title),style=MaterialTheme.typography.titleMedium);Text(L(section.detail))}}}
        }
    }}
}
@Composable fun UpdateNotice(ready:Boolean,blocked:Boolean,open:()->Unit) {
    val context=LocalContext.current
    val prefs=remember{context.getSharedPreferences("updates",0)}
    var showing by remember{mutableStateOf(false)}
    val current=remember{AndroidUpdates.entries(context).firstOrNull()}
    LaunchedEffect(ready,blocked){if(ready&&!blocked&&prefs.getString("shown",null)!=AndroidUpdates.VERSION&&current!=null){prefs.edit().putString("shown",AndroidUpdates.VERSION).apply();showing=true}}
    if(showing&&current!=null)ModalBottomSheet(onDismissRequest={showing=false}){
        Column(Modifier.fillMaxWidth().padding(24.dp).navigationBarsPadding(),verticalArrangement=Arrangement.spacedBy(14.dp)){
            Icon(Icons.Outlined.AutoAwesome,null);Text(L(current.title),style=MaterialTheme.typography.headlineSmall)
            current.summary.forEach{Text("• "+L(it))}
            Button(onClick={showing=false;open()},modifier=Modifier.fillMaxWidth(),shapes=ButtonDefaults.shapes()){Text(L("Налаштування → Оновлення"))}
        }
    }
}
