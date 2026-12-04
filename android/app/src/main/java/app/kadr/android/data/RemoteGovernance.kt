package app.kadr.android.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.*

object RemoteGovernance {
    val runtime=MutableStateFlow<JsonObject?>(null)
    val role=MutableStateFlow("user")
    var userID:String?=null;private set
    private val mutex=Mutex()
    fun allowed(kind:String,key:String,value:JsonObject?=runtime.value):Boolean=value?.get("appearance")?.jsonArray?.any{it.jsonObject["kind"]?.jsonPrimitive?.content==kind&&it.jsonObject["key"]?.jsonPrimitive?.content==key} ?: (kind!="seasonal")
    fun founder(profile:Profile):Boolean=if(profile.id==userID)role.value=="owner" else profile.accountRole=="owner"
    fun newer(left:String,right:String):Boolean {
        val a=left.split('.').map{it.toIntOrNull()?:0};val b=right.split('.').map{it.toIntOrNull()?:0}
        for(i in 0 until maxOf(a.size,b.size)){val d=(a.getOrNull(i)?:0).compareTo(b.getOrNull(i)?:0);if(d!=0)return d>0};return false
    }
    suspend fun refresh(context:Context,token:String,owner:String?) {
        if(!mutex.tryLock())return
        try {
            if(userID!=owner){userID=owner;role.value="user"}
            val prefs=context.getSharedPreferences("governance",0)
            if(runtime.value==null)runtime.value=prefs.getString("runtime",null)?.let{runCatching{Codec.parseToJsonElement(it).jsonObject}.getOrNull()}
            try {
                val value=Codec.parseToJsonElement(KadrHttp.request(CloudConfig.API+"/runtime?platform=android").decodeToString()).jsonObject
                if(value["platform"]?.jsonPrimitive?.content=="android"){runtime.value=value;prefs.edit().putString("runtime",value.toString()).apply()}
            }catch(error:Exception){if(error is kotlinx.coroutines.CancellationException)throw error}
            if(owner!=null&&token.isNotEmpty())try {
                val value=Codec.parseToJsonElement(KadrHttp.request(CloudConfig.API+"/account/access",bearer=token).decodeToString()).jsonObject
                if(value["userID"]?.jsonPrimitive?.content==owner)role.value=value["role"]?.jsonPrimitive?.content ?: "user"
            }catch(error:Exception){if(error is kotlinx.coroutines.CancellationException)throw error}
        }finally{mutex.unlock()}
    }
}
