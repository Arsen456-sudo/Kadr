package app.kadr.android.data

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.serialization.json.*

/** Operator-controlled availability. Normal users have read-only access to these flags. */
object RemoteFeatures {
    private val mutable = MutableStateFlow(true)
    val inboxEnabled = mutable.asStateFlow()
    private val mutex = Mutex()
    fun restore(context:Context) { mutable.value=context.getSharedPreferences("features",0).getBoolean("android.inbox",true) }
    suspend fun refresh(context:Context) {
        if(!mutex.tryLock())return
        try {
            val value=Codec.parseToJsonElement(KadrHttp.request(CloudConfig.API+"/features?platform=android").decodeToString()).jsonObject
            if(value["platform"]?.jsonPrimitive?.content!="android")return
            val enabled=value["inboxEnabled"]?.jsonPrimitive?.booleanOrNull ?: return
            context.getSharedPreferences("features",0).edit().putBoolean("android.inbox",enabled).apply()
            mutable.value=enabled
        }finally{mutex.unlock()}
    }
}
