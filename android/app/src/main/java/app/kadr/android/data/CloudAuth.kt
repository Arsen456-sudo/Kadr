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
class HttpFailure(val status:Int,val failure:AppFailure):java.io.IOException(failure.code)
object KadrHttp {
    private val client=okhttp3.OkHttpClient.Builder().connectTimeout(10,java.util.concurrent.TimeUnit.SECONDS).readTimeout(25,java.util.concurrent.TimeUnit.SECONDS).writeTimeout(90,java.util.concurrent.TimeUnit.SECONDS).retryOnConnectionFailure(false).build()
    private fun requestObject(url:String,method:String,body:ByteArray?,bearer:String,key:String?,mime:String):okhttp3.Request {
        val content=if(body!=null || method in listOf("POST","PUT","PATCH")) (body ?: ByteArray(0)).toRequestBody(mime.toMediaType()) else null
        return okhttp3.Request.Builder().url(url).method(method,content).header("X-Kadr-Request-ID",java.util.UUID.randomUUID().toString()).apply {
            if(bearer.isNotBlank())header("Authorization","Bearer $bearer")
            key?.let{header("apikey",it)}
            if(java.net.URI(url).host==java.net.URI(CloudConfig.API).host){header("X-Kadr-Platform","android");header("X-Kadr-Version",app.kadr.android.ui.AndroidUpdates.VERSION);header("User-Agent","Kadr-Android")}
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
        val body=response.body?.string().orEmpty()
        throw HttpFailure(response.code,AppFailure.http(response.code,body,response.header("X-Kadr-Request-ID"),AppFailure.operation(response.request.url.toString(),response.request.method)))
    }
    suspend fun request(url:String,method:String="GET",body:ByteArray?=null,bearer:String="",key:String?=null,mime:String="application/json"):ByteArray {
        val request=requestObject(url,method,body,bearer,key,mime)
        val path=java.net.URI(url).path
        val retry=method in setOf("GET","HEAD") || (method=="POST" && path.startsWith("/conversations/") && path.endsWith("/messages"))
        val attempts=if(retry)3 else 1
        for(attempt in 0 until attempts) {
            try{return execute(request){response->validate(response);response.body?.bytes() ?: ByteArray(0)}}
            catch(error:Exception) {
                if(error is kotlinx.coroutines.CancellationException)throw error
                val failure=AppFailure.wrap(error,AppFailure.operation(url,method))
                val transient=error is java.net.SocketTimeoutException || error is java.net.SocketException || (error is HttpFailure && failure.retryable)
                if(!transient || attempt+1==attempts)throw if(error is HttpFailure)error else failure.copy(requestID=request.header("X-Kadr-Request-ID"))
                kotlinx.coroutines.delay((200L shl attempt)+kotlin.random.Random.nextLong(0,101))
            }
        }
        error("Unreachable retry state")
    }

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
