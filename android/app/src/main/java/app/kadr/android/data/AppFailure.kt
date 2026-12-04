package app.kadr.android.data

import java.io.IOException
import java.net.*
import java.util.UUID
import javax.net.ssl.SSLException
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.*

/** Stable diagnostics deliberately exclude raw exception messages, payloads and credentials. */
data class AppFailure(val code:String,val source:String,val operation:String="app.operation",val status:Int?=null,val requestID:String?=null,val retryable:Boolean=false):IOException(code) {
    fun report(version:String):String=listOfNotNull(code,"Source: $source","Operation: $operation",status?.let{"HTTP: $it"},requestID?.let{"Request: $it"},"Retryable: ${if(retryable)"YES"else"NO"}","Kadr for Android $version").joinToString("\n")
    companion object {
        fun operation(url:String,method:String):String=when(runCatching{URI(url).path.split('/').getOrNull(1)}.getOrNull()) {
            "conversations"->if(method=="POST")"chat.send"else"chat.fetch"
            "sync"->if(method=="POST")"sync.push"else"sync.pull"
            "assets"->"media.transfer";"auth"->"auth.session";"features"->"features.fetch"
            "users","profiles","me"->"profile.request";else->"app.request"
        }
        fun http(status:Int,body:String,requestID:String?,operation:String):AppFailure {
            val data=runCatching{Codec.parseToJsonElement(body).jsonObject}.getOrNull()
            val known=setOf("KDR-2001","KDR-2002","KDR-3001","KDR-3002","KDR-4001","KDR-4002","KDR-6001","KDR-6002","KDR-6003","KDR-7001","KDR-8001")
            val raw=data?.get("diagnosticCode")?.jsonPrimitive?.contentOrNull
            val code=raw?.takeIf{it in known} ?: when(status){401->"KDR-2001";403->"KDR-2002";409->"KDR-6001";429->"KDR-3002";404->"KDR-6003";in 500..599->"KDR-3001";else->"KDR-6002"}
            val id=(requestID ?: data?.get("requestId")?.jsonPrimitive?.contentOrNull)?.let{runCatching{UUID.fromString(it).toString()}.getOrNull()}
            return AppFailure(code,if(status==401||status==403)"AUTH"else"SERVER",operation,status,id,code in setOf("KDR-3001","KDR-3002"))
        }
        fun wrap(error:Throwable,operation:String="app.operation"):AppFailure=when(error) {
            is AppFailure->error
            is HttpFailure->error.failure
            is SSLException->AppFailure("KDR-1003","NETWORK",operation)
            is SocketTimeoutException->AppFailure("KDR-1002","NETWORK",operation,requestID=UUID.randomUUID().toString(),retryable=true)
            is UnknownHostException,is ConnectException,is SocketException->AppFailure("KDR-1001","NETWORK",operation,requestID=UUID.randomUUID().toString(),retryable=true)
            is SerializationException->AppFailure("KDR-4001","PROTOCOL",operation)
            is IllegalArgumentException->AppFailure("KDR-6002","CLIENT",operation)
            is IOException->AppFailure("KDR-1001","NETWORK",operation,requestID=UUID.randomUUID().toString(),retryable=true)
            else->AppFailure("KDR-9000","CLIENT",operation)
        }
    }
}
