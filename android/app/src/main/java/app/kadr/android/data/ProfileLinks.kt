package app.kadr.android.data

import android.net.Uri
import java.util.Locale
object ProfileLinks {
    fun handle(value:String?):String? {
        val text=value?.trim()?.takeIf{it.isNotEmpty()} ?: return null
        val handle=if(text.startsWith("kadr:",true)) {
            val uri=runCatching{Uri.parse(text)}.getOrNull() ?: return null
            if(!uri.host.equals("profile",true) || uri.pathSegments.size!=1 || uri.query!=null || uri.fragment!=null)return null
            uri.pathSegments.first()
        } else text.removePrefix("@")
        return handle.lowercase(Locale.ROOT).takeIf{Regex("[a-z0-9._]{3,30}").matches(it)}
    }
}
