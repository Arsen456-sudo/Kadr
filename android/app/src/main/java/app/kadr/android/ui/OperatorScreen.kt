@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.L
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*

@Composable fun OperatorScreen(vm:KadrViewModel,back:()->Unit) {
    var state by remember{mutableStateOf<JsonObject?>(null)}
    var policy by remember{mutableStateOf<JsonObject?>(null)}
    val latest=rememberTextFieldState();val minimum=rememberTextFieldState();val url=rememberTextFieldState()
    val scope=rememberCoroutineScope()
    fun submit(command:JsonObject){scope.launch{try{vm.governance(command);state=vm.operatorState()}catch(e:Exception){vm.reportFailure(e)}}}
    LaunchedEffect(Unit){try{state=vm.operatorState()}catch(e:Exception){vm.reportFailure(e)}}
    FloatingPage(L("Керування Кадром"),back){padding->LazyColumn(contentPadding=padding,verticalArrangement=Arrangement.spacedBy(8.dp)){
        val policies=state?.get("policies")?.jsonArray.orEmpty()
        if(policies.isNotEmpty())item{Text(L("Оновлення"),style=MaterialTheme.typography.titleLarge)}
        items(policies){value->val row=value.jsonObject
            IslandListItem(headlineContent={Text(row["platform"]!!.jsonPrimitive.content.uppercase())},supportingContent={Text(row["latest_version"]!!.jsonPrimitive.content)},onClick={
                policy=row;latest.edit{replace(0,length,row["latest_version"]!!.jsonPrimitive.content)};minimum.edit{replace(0,length,row["minimum_version"]!!.jsonPrimitive.content)};url.edit{replace(0,length,row["download_url"]?.jsonPrimitive?.contentOrNull.orEmpty())}
            })
        }
        val queue=state?.get("queue")?.jsonObject
        val reports=queue?.get("reports")?.jsonArray.orEmpty()
        if(reports.isNotEmpty())item{Text(L("Скарги на розгляд"),style=MaterialTheme.typography.titleLarge)}
        items(reports){value->val row=value.jsonObject
            OutlinedCard{Column(Modifier.padding(12.dp)){
                Text(row["reason"]!!.jsonPrimitive.content)
                TextButton(onClick={submit(buildJsonObject{put("op","resolve_report");put("id",row.getValue("id"));put("status","dismissed")})}){Text(L("Відхилити скаргу"))}
                TextButton(onClick={scope.launch{try{
                    vm.governance(buildJsonObject{put("reason",row.getValue("reason"));if(row["target_type"]?.jsonPrimitive?.content=="post"){put("op","hide_post");put("postID",row.getValue("target_id"))}else{put("op","restrict");put("userID",row.getValue("target_id"));put("scope","account");put("expiresAt",java.time.Instant.now().plusSeconds(86400).toString())}})
                    submit(buildJsonObject{put("op","resolve_report");put("id",row.getValue("id"));put("status","resolved")})
                }catch(e:Exception){vm.reportFailure(e)}}}){Text(L("Вжити заходів"))}
            }}
        }
        val appeals=queue?.get("appeals")?.jsonArray.orEmpty()
        if(appeals.isNotEmpty())item{Text(L("Оскарження"),style=MaterialTheme.typography.titleLarge)}
        items(appeals){value->val row=value.jsonObject
            OutlinedCard{Column(Modifier.padding(12.dp)){Text(row["reason"]!!.jsonPrimitive.content)
                listOf("accepted" to L("Прийняти оскарження"),"rejected" to L("Відхилити оскарження")).forEach{(status,title)->TextButton(onClick={submit(buildJsonObject{put("op","resolve_appeal");put("id",row.getValue("id"));put("status",status);put("response",title)})}){Text(title)}}
            }}
        }
        val appearance=state?.get("appearance")?.jsonArray.orEmpty()
        if(appearance.isNotEmpty())item{Text(L("Доступність оформлень"),style=MaterialTheme.typography.titleLarge)}
        items(appearance){value->val row=value.jsonObject
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.SpaceBetween){Text(listOf("platform","kind","key").joinToString(" · "){row[it]!!.jsonPrimitive.content},Modifier.weight(1f));Switch(row["enabled"]!!.jsonPrimitive.boolean,{enabled->submit(buildJsonObject{put("op","appearance");listOf("platform","kind","key","configuration").forEach{put(it,row.getValue(it))};put("enabled",enabled);row["starts_at"]?.let{put("startsAt",it)};row["ends_at"]?.let{put("endsAt",it)}})})}
        }
    }}
    if(policy!=null)AlertDialog(onDismissRequest={policy=null},title={Text(L("Оновлення"))},text={Column{OutlinedTextField(state=latest,label={Text(L("Остання версія"))});OutlinedTextField(state=minimum,label={Text(L("Мінімальна версія"))});OutlinedTextField(state=url,label={Text(L("Посилання на оновлення"))})}},confirmButton={TextButton(onClick={submit(buildJsonObject{put("op","release_policy");put("platform",policy!!.getValue("platform"));put("latestVersion",latest.text.toString());put("minimumVersion",minimum.text.toString());put("downloadURL",url.text.toString());put("promptEnabled",true)});policy=null}){Text(L("Зберегти"))}},dismissButton={TextButton(onClick={policy=null}){Text(L("Скасувати"))}})
}

@Composable fun ReportContentDialog(vm:KadrViewModel,type:String,id:String,dismiss:()->Unit) {
    val reason=rememberTextFieldState();val scope=rememberCoroutineScope();var sending by remember{mutableStateOf(false)}
    AlertDialog(onDismissRequest={if(!sending)dismiss()},title={Text(L("Поскаржитися"))},text={OutlinedTextField(state=reason,label={Text(L("Причина"))})},confirmButton={TextButton(enabled=!sending&&reason.text.length>=3,onClick={sending=true;scope.launch{try{vm.governance(buildJsonObject{put("op","report");put("targetType",type);put("targetID",id);put("reason",reason.text.toString())});dismiss()}catch(e:Exception){vm.reportFailure(e)}finally{sending=false}}}){Text(L("Надіслати"))}},dismissButton={TextButton(onClick=dismiss){Text(L("Скасувати"))}})
}
