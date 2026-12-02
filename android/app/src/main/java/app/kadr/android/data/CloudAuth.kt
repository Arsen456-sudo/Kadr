package app.kadr.android.data

import app.kadr.android.L


import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.net.HttpURLConnection
import java.net.URI
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody

object CloudConfig {
    const val API="https://kadr-api.kadr-cloud.workers.dev"
    const val AUTH="https://hbjoppiriajyzvogcskk.supabase.co"
    const val KEY="sb_publishable_DQ4cu7BY_lEA_Wmy82u6pA_ORG2JBbK"
}
class HttpFailure(val status:Int,message:String):java.io.IOException(message)
object KadrHttp {
    private val client=okhttp3.OkHttpClient.Builder().connectTimeout(15,java.util.concurrent.TimeUnit.SECONDS).readTimeout(90,java.util.concurrent.TimeUnit.SECONDS).build()
    private fun requestObject(url:String,method:String,body:ByteArray?,bearer:String,key:String?,mime:String):okhttp3.Request {
        val content=if(body!=null || method in listOf("POST","PUT","PATCH")) (body ?: ByteArray(0)).toRequestBody(mime.toMediaType()) else null
        return okhttp3.Request.Builder().url(url).method(method,content).apply {
            if(bearer.isNotBlank())header("Authorization","Bearer $bearer")
            key?.let{header("apikey",it)}
            if(java.net.URI(url).host==java.net.URI(CloudConfig.API).host){header("X-Kadr-Platform","android");header("User-Agent","Kadr-Android")}
        }.build()
    }
    private suspend fun <T> execute(request:okhttp3.Request,read:(okhttp3.Response)->T):T=kotlinx.coroutines.suspendCancellableCoroutine { continuation ->
        val call=client.newCall(request);continuation.invokeOnCancellation{call.cancel()}
        call.enqueue(object:okhttp3.Callback {
            override fun onFailure(call:okhttp3.Call,error:java.io.IOException){if(continuation.isActive)continuation.resumeWith(Result.failure(error))}
            override fun onResponse(call:okhttp3.Call,response:okhttp3.Response){
                val result=runCatching{response.use{read(it)}}
                if(continuation.isActive)continuation.resumeWith(result)
            }
        })
    }
    private fun validate(response:okhttp3.Response) {
        if(response.isSuccessful)return
        val value=runCatching{Codec.parseToJsonElement(response.body?.string().orEmpty()).jsonObject}.getOrNull()
        val message=listOf("error_description","msg","message","error").firstNotNullOfOrNull{(value?.get(it) as? JsonPrimitive)?.contentOrNull} ?: "HTTP ${response.code}"
        throw HttpFailure(response.code,L(message))
    }
    suspend fun request(url:String,method:String="GET",body:ByteArray?=null,bearer:String="",key:String?=null,mime:String="application/json"):ByteArray=
        execute(requestObject(url,method,body,bearer,key,mime)){response->validate(response);response.body?.bytes() ?: ByteArray(0)}
    suspend fun download(url:String,bearer:String,target:java.io.File) {
        execute(requestObject(url,"GET",null,bearer,null,"application/octet-stream")){response->
            validate(response);val atomic=android.util.AtomicFile(target);var output:java.io.FileOutputStream?=null
            try{output=atomic.startWrite();checkNotNull(response.body).byteStream().use{it.copyTo(output,65536)};atomic.finishWrite(output)}
            catch(failure:Exception){output?.let(atomic::failWrite);throw failure}
        }
    }
}
class CloudAuth(private val vault:SessionVault) {
    private val mutex=Mutex()
    var session:ApiSession?=null;private set
    suspend fun restore() {
        session=withContext(Dispatchers.IO){vault.load()}?.takeIf { it.baseURL==CloudConfig.API && !it.refreshToken.isNullOrBlank() }
    }
    private suspend fun auth(path:String,body:JsonObject):JsonObject=Codec.parseToJsonElement(KadrHttp.request(CloudConfig.AUTH+"/auth/v1/"+path,"POST",Codec.encodeToString(JsonObject.serializer(),body).toByteArray(),key=CloudConfig.KEY).decodeToString()).jsonObject
    suspend fun requestCode(email:String) { auth("otp",buildJsonObject { put("email",email.trim());put("create_user",true) }) }
    suspend fun verify(email:String,code:String):ApiSession=mutex.withLock {
        val uri=runCatching{android.net.Uri.parse(code.trim())}.getOrNull()
        val link=uri?.takeIf{it.host==android.net.Uri.parse(CloudConfig.AUTH).host}?.getQueryParameter("token_hash")
        val value=auth("verify",buildJsonObject {
            if(link!=null){val type=uri?.getQueryParameter("type") ?: "email";require(type in listOf("email","magiclink","signup"));put("token_hash",link);put("type",type)}
            else{put("email",email.trim());put("token",code.trim());put("type","email")}
        });save(value)
    }
    private suspend fun save(value:JsonObject):ApiSession {
        val user=WireIds.canonical(value.getValue("user").jsonObject.getValue("id").jsonPrimitive.content)
        val next=ApiSession(CloudConfig.API,user,value.getValue("access_token").jsonPrimitive.content,value.getValue("refresh_token").jsonPrimitive.content,
            value["expires_at"]?.jsonPrimitive?.longOrNull ?: (System.currentTimeMillis()/1000+(value["expires_in"]?.jsonPrimitive?.longOrNull ?: 3600)))
        withContext(Dispatchers.IO){vault.save(next)};session=next;return next
    }
    suspend fun accessToken():String=mutex.withLock {
        val current=session ?: return@withLock ""
        if(current.expiresAt>System.currentTimeMillis()/1000+60)return@withLock current.token
        val refresh=checkNotNull(current.refreshToken)
        try { save(auth("token?grant_type=refresh_token",buildJsonObject { put("refresh_token",refresh) })).token }
        catch(failure:HttpFailure){if(failure.status in listOf(400,401,403)){session=null;withContext(Dispatchers.IO){vault.clear()}};throw failure}
    }
    suspend fun signOut()=mutex.withLock {
        val previous=session;session=null;withContext(Dispatchers.IO){vault.clear()}
        if(previous!=null)runCatching { KadrHttp.request(CloudConfig.AUTH+"/auth/v1/logout?scope=local","POST","{}".toByteArray(),previous.token,CloudConfig.KEY) }
        Unit
    }
}
