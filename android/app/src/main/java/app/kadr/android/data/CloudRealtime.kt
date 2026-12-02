package app.kadr.android.data

import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import okhttp3.*
import java.util.concurrent.atomic.AtomicInteger

/** Phoenix v1 websocket events invalidate the authorized cache; RLS owns visibility. */
class CloudRealtime(private val scope:CoroutineScope,private val token:suspend()->String,private val changed:()->Unit,private val featureChanged:()->Unit=changed) {
    private val client=OkHttpClient.Builder().readTimeout(0,java.util.concurrent.TimeUnit.MILLISECONDS).build()
    private var job:Job?=null
    private var socket:WebSocket?=null
    private val sequence=AtomicInteger()
    fun start(){if(job?.isActive==true)return;job=scope.launch {
        var retry=1000L
        while(isActive) {
            val closed=CompletableDeferred<Unit>();var heartbeat:Job?=null
            try {
                val bearer=token();val join=sequence.incrementAndGet().toString()
                fun event(topic:String,name:String,payload:JsonObject,ref:String=sequence.incrementAndGet().toString()):String=buildJsonObject {
                    put("topic",topic);put("event",name);put("payload",payload);put("ref",ref);if(topic!="phoenix")put("join_ref",join)
                }.toString()
                val tables=listOf("profiles","posts","messages","message_reactions","post_likes","comments","follows","activities","app_features")
                val request=Request.Builder().url(CloudConfig.AUTH.replace("https://","wss://")+"/realtime/v1/websocket?apikey="+CloudConfig.KEY+"&vsn=1.0.0").build()
                socket=client.newWebSocket(request,object:WebSocketListener(){
                    override fun onOpen(webSocket:WebSocket,response:Response){
                        webSocket.send(event("realtime:kadr","phx_join",buildJsonObject {
                            put("config",buildJsonObject {
                                put("private",false);put("broadcast",buildJsonObject{put("ack",false);put("self",false)});put("presence",buildJsonObject{put("enabled",false)})
                                put("postgres_changes",JsonArray(tables.map{table->buildJsonObject{put("event","*");put("schema","public");put("table",table)}}))
                            });if(bearer.isNotBlank())put("access_token",bearer)
                        },join));scope.launch{changed()}
                    }
                    override fun onMessage(webSocket:WebSocket,text:String){
                        val message=runCatching{Codec.parseToJsonElement(text).jsonObject}.getOrNull() ?: return
                        val name=message["event"]?.jsonPrimitive?.content
                        if(name=="postgres_changes")scope.launch{
                            val payload=message["payload"]?.jsonObject
                            val table=payload?.get("data")?.jsonObject?.get("table")?.jsonPrimitive?.content ?: payload?.get("table")?.jsonPrimitive?.content
                            if(table=="app_features")featureChanged()else changed()
                        }
                        if(name in listOf("phx_error","phx_close") || (name=="phx_reply" && message["payload"]?.jsonObject?.get("status")?.jsonPrimitive?.content=="error"))closed.complete(Unit)
                    }
                    override fun onFailure(webSocket:WebSocket,t:Throwable,response:Response?){closed.complete(Unit)}
                    override fun onClosed(webSocket:WebSocket,code:Int,reason:String){closed.complete(Unit)}
                })
                heartbeat=launch {
                    var current=bearer;var ticks=0
                    while(isActive){delay(20000);val next=token();if(next!=current){socket?.send(event("realtime:kadr","access_token",buildJsonObject{put("access_token",next)}));current=next};socket?.send(event("phoenix","heartbeat",buildJsonObject{}));if(++ticks%15==0)changed()}
                }
                closed.await();retry=1000
            }catch(failure:Exception){if(failure is CancellationException)throw failure}
            finally{heartbeat?.cancel();socket?.cancel();socket=null}
            delay(retry);retry=minOf(retry*2,30000)
        }
    }}
    fun stop(){job?.cancel();job=null;socket?.cancel();socket=null}
}
