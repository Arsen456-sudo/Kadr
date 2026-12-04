@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.L
import app.kadr.android.data.*
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*

@Composable fun GovernanceScreen(vm:KadrViewModel,back:()->Unit) {
    var operator by remember{mutableStateOf(false)}
    if(operator){OperatorScreen(vm){operator=false};return}
    val role by RemoteGovernance.role.collectAsState()
    var data by remember{mutableStateOf<JsonObject?>(null)}
    var target by remember{mutableStateOf<JsonObject?>(null)}
    var assigning by remember{mutableStateOf(false)}
    val reason=rememberTextFieldState();val identifier=rememberTextFieldState()
    val scope=rememberCoroutineScope()
    fun submit(value:JsonObject){scope.launch{try{vm.governance(value);data=vm.governance(buildJsonObject{put("op","my_moderation")})}catch(e:Exception){vm.reportFailure(e)}}}
    LaunchedEffect(Unit){try{data=vm.governance(buildJsonObject{put("op","my_moderation")})}catch(e:Exception){vm.reportFailure(e)}}
    FloatingPage(L("Акаунт і модерація"),back){padding->LazyColumn(contentPadding=padding,verticalArrangement=Arrangement.spacedBy(8.dp)){
        item{Text(when(role){"owner"->L("Засновник");"admin"->L("Адміністратор");"moderator"->L("Модератор");else->L("Користувач")},style=MaterialTheme.typography.headlineMedium)}
        item{Text(RemoteGovernance.userID.orEmpty(),style=MaterialTheme.typography.bodySmall)}
        if(role in listOf("owner","admin","moderator"))item{Button(onClick={operator=true}){Text(L("Керування Кадром"))}}
        if(role=="owner")item{Button(onClick={assigning=true}){Text(L("Призначити роль"))}}
        for(kind in listOf("restrictions","posts","appeals","reports")) {
            val rows=data?.get(kind)?.jsonArray.orEmpty()
            if(rows.isNotEmpty())item{Text(L(when(kind){"restrictions"->"Обмеження";"posts"->"Прихована публікація";"appeals"->"Оскарження";else->"Моя скарга"}),style=MaterialTheme.typography.titleMedium)}
            items(rows){value->val row=value.jsonObject
                IslandListItem(headlineContent={Text(row["reason"]?.jsonPrimitive?.contentOrNull ?: row["status"]?.jsonPrimitive?.contentOrNull.orEmpty())},supportingContent={Text(row["response"]?.jsonPrimitive?.contentOrNull.orEmpty())},onClick={if(kind in listOf("restrictions","posts"))target=buildJsonObject{put("op","appeal");if(kind=="restrictions")put("restrictionID",row.getValue("id"))else put("postID",row.getValue("post_id"))}})
            }
        }
    }}
    if(target!=null)AlertDialog(onDismissRequest={target=null},title={Text(L("Причина оскарження"))},text={OutlinedTextField(state=reason)},confirmButton={TextButton(onClick={submit(JsonObject(target!!+mapOf("reason" to JsonPrimitive(reason.text.toString()))));target=null}){Text(L("Надіслати"))}},dismissButton={TextButton(onClick={target=null}){Text(L("Скасувати"))}})
    if(assigning)AlertDialog(onDismissRequest={assigning=false},title={Text(L("ID або підтверджена пошта"))},text={Column{OutlinedTextField(state=identifier);listOf("user","moderator","admin","owner").forEach{value->TextButton(onClick={submit(buildJsonObject{put("op","set_role");put("identifier",identifier.text.toString());put("role",value)});assigning=false}){Text(L(when(value){"owner"->"Засновник";"admin"->"Адміністратор";"moderator"->"Модератор";else->"Користувач"}))}}}},confirmButton={TextButton(onClick={assigning=false}){Text(L("Скасувати"))}})
}

@Composable fun ServerUpdateNotice() {
    val runtime by RemoteGovernance.runtime.collectAsState()
    val context=LocalContext.current
    val prefs=remember{context.getSharedPreferences("updates",0)}
    var dismissed by remember{mutableStateOf(prefs.getString("remoteDismissed",null))}
    val policy=runtime?.get("policy")?.jsonObject ?: return
    val latest=policy["latest_version"]?.jsonPrimitive?.content ?: return
    val minimum=policy["minimum_version"]?.jsonPrimitive?.content ?: "0.0.0"
    val url=policy["download_url"]?.jsonPrimitive?.contentOrNull?.takeIf{it.startsWith("https://")} ?: return
    val required=RemoteGovernance.newer(minimum,AndroidUpdates.VERSION)
    if(required||(policy["prompt_enabled"]?.jsonPrimitive?.booleanOrNull==true&&RemoteGovernance.newer(latest,AndroidUpdates.VERSION)&&dismissed!=latest)) {
        fun close(){if(!required){dismissed=latest;prefs.edit().putString("remoteDismissed",latest).apply()}}
        AlertDialog(onDismissRequest={close()},title={Text(L(if(required)"Потрібне оновлення"else"Доступне оновлення"))},text={Text(L("Нова версія Кадру")+" · "+latest)},confirmButton={TextButton(onClick={context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(url)))}){Text(L("Оновити"))}},dismissButton={if(!required)TextButton(onClick={close()}){Text(L("Пізніше"))}})
    }
}
