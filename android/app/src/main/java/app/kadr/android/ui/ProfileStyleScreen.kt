@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*

@Composable fun ProfileStyleScreen(vm:KadrViewModel,state:AppState,back:()->Unit) {
    val catalog by RemoteGovernance.runtime.collectAsState()
    val person=state.active
    if(person==null){FloatingPage(L("Стиль профілю"),back){EmptyMessage(L("Спочатку увійди в акаунт."),L("Профіль"))};return}
    var preview by remember{mutableStateOf<String?>(null)}
    val styles=listOf("atmosphere" to L("Атмосфера"),"minimal" to L("Мінімалізм"),"cinema" to L("Кінематографічний"),"vivid" to L("Яскравий"))
    val availableStyles=styles.filter{RemoteGovernance.allowed("profile",it.first,catalog)}
    val screenWidth=LocalConfiguration.current.screenWidthDp.dp
    fun sample(theme:String):AppState=state.copy(studios=state.studios+(person.id to state.studio.copy(appearance=state.studio.appearance.copy(theme=theme))))
    FloatingPage(L("Стиль профілю"),back){padding->LazyColumn(contentPadding=padding,verticalArrangement=Arrangement.spacedBy(20.dp)){
        item{Text(L("Справжній вигляд твого профілю. Обери стиль — він застосовується одразу."),style=MaterialTheme.typography.bodyLarge)}
        items(availableStyles,key={it.first}){(key,title)->
            OutlinedCard(border=BorderStroke(if(state.studio.appearance.theme==key)2.dp else 1.dp,if(state.studio.appearance.theme==key)MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outlineVariant)) {
                BoxWithConstraints(Modifier.fillMaxWidth().height(390.dp).clip(MaterialTheme.shapes.large)) {
                    val scale=maxWidth.value/screenWidth.value
                    Box(Modifier.requiredSize(screenWidth,390.dp/scale).graphicsLayer{scaleX=scale;scaleY=scale;transformOrigin=TransformOrigin(0f,0f)}.clearAndSetSemantics{}) {
                        ProfileScreen(vm,sample(key),person.id,{},{},{},{},preview=true)
                    }
                    Box(Modifier.matchParentSize().clickable{preview=key})
                }
                Row(Modifier.fillMaxWidth().padding(16.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                    Column(Modifier.weight(1f)){Text(title,style=MaterialTheme.typography.titleLarge);Text(if(state.studio.appearance.theme==key)L("Обрано") else L("Попередній перегляд профілю"),style=MaterialTheme.typography.bodySmall)}
                    FilledTonalButton(onClick={vm.act{changeStudio{it.copy(appearance=it.appearance.copy(theme=key))}}},shapes=ButtonDefaults.shapes()){if(state.studio.appearance.theme==key)Icon(Icons.Outlined.Check,null)else Text(L("Застосувати"))}
                }
            }
        }
    }}
    preview?.let{theme->Dialog(onDismissRequest={preview=null},properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=false)){
        Box(Modifier.fillMaxSize()) {
            ProfileScreen(vm,sample(theme),person.id,{},{},{},{preview=null},preview=true)
            Box(Modifier.align(Alignment.TopStart).statusBarsPadding().padding(start=16.dp,top=10.dp)){CircleAction(Icons.Outlined.Close,L("Закрити"),{preview=null},visualSize=44.dp)}
        }
    }}
}
