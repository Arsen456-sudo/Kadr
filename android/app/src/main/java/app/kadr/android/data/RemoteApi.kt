package app.kadr.android.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import java.io.File
import java.net.HttpURLConnection
import java.net.URI
import java.net.URLEncoder
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

@Serializable data class ApiSession(val baseURL: String, val userID: String, val token: String, val refreshToken: String? = null, val expiresAt: Long = Long.MAX_VALUE)

class SessionVault(context: Context) {
    private val file = AtomicFile(File(context.filesDir, "session.enc"))
    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return (store.getKey("kadr-session", null) as? SecretKey) ?: KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder("kadr-session", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    fun save(session: ApiSession) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val data = cipher.iv + cipher.doFinal(Codec.encodeToString(session).toByteArray())
        val stream = file.startWrite()
        try { stream.write(data); file.finishWrite(stream) } catch (failure: Exception) { file.failWrite(stream); throw failure }
    }
    fun load(): ApiSession? = runCatching {
        if (!file.baseFile.exists()) return null
        val data = file.readFully()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data.copyOfRange(0, 12))) }
        Codec.decodeFromString<ApiSession>(cipher.doFinal(data.copyOfRange(12, data.size)).decodeToString())
    }.getOrNull()
    fun clear() = file.delete()
}

/** Authenticated adapter for the same deployed API and resumable uploads as iOS. */
class RemoteApi(private val session: ApiSession, private val token: suspend () -> String = { session.token }) {
    private var lastFullPull = 0L
    init { val url=URI(session.baseURL);require(url.scheme=="https" && url.host!=null && url.userInfo==null && url.query==null && url.fragment==null) }
    private suspend fun request(path: String, method: String="GET", body: ByteArray?=null, mime: String="application/json"): ByteArray =
        KadrHttp.request(session.baseURL.trimEnd('/')+"/"+path,method,body,token(),mime=mime)
    private inline fun <reified T> decode(bytes: ByteArray): T = Codec.decodeFromJsonElement(WireIds.normalize(Codec.parseToJsonElement(bytes.decodeToString())))
    suspend fun me(): Profile = decode(request("me"))
    suspend fun createProfile(profile: Profile): Profile = decode(request("profiles","POST",Codec.encodeToString(profile).toByteArray()))
    suspend fun search(handle: String): List<Profile> = decode(request("users?handle="+URLEncoder.encode(handle.trim().removePrefix("@"),"UTF-8")))
    suspend fun follow(id: String, following: Boolean) { request("users/$id/follow",if(following)"PUT" else "DELETE") }
    suspend fun conversations(): List<ConversationSummary> = decode(request("conversations"))
    suspend fun messages(peer: String): List<Message> = decode(request("conversations/$peer/messages"))
    suspend fun send(peer: String, message: Message): Message = decode(request("conversations/$peer/messages","POST",Codec.encodeToString(message).toByteArray()))
    private fun safeFile(name: String) { require(Regex("[A-Za-z0-9][A-Za-z0-9._-]{0,199}").matches(name) && !name.contains("..")) }
    suspend fun upload(file: File) {
        safeFile(file.name)
        if (!file.exists()) { request("assets/${file.name}","HEAD");return }
        val bytes=file.length();require(bytes>0)
        val detected=android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
        val mime=detected?.takeIf { it.startsWith("image/") || it.startsWith("video/") || it.startsWith("audio/") } ?: "application/octet-stream"
        val start=Codec.parseToJsonElement(request("assets/${file.name}/uploads","POST",Codec.encodeToString(buildJsonObject { put("bytes",bytes);put("contentType",mime) }).toByteArray()).decodeToString()).jsonObject
        if(start["ready"]?.jsonPrimitive?.booleanOrNull==true)return
        val chunk=start["chunkBytes"]?.jsonPrimitive?.intOrNull ?: 8388608;require(chunk in 1..10485760)
        val completed=start["parts"]?.jsonArray.orEmpty().mapNotNull { it.jsonObject["partNumber"]?.jsonPrimitive?.intOrNull }.toSet()
        java.io.RandomAccessFile(file,"r").use { input ->
            val count=(bytes+chunk-1)/chunk;require(count<=10000)
            for(part in 1..count.toInt()) {
                if(part in completed)continue
                val offset=(part-1).toLong()*chunk;val size=minOf(chunk.toLong(),bytes-offset).toInt()
                val data=withContext(Dispatchers.IO) { check(file.length()==bytes);input.seek(offset);ByteArray(size).also(input::readFully) }
                request("assets/${file.name}/uploads/parts/$part","PUT",data,"application/octet-stream")
            }
        }
        request("assets/${file.name}/uploads/complete","POST","{}".toByteArray())
    }
    suspend fun synchronize(repository: LocalRepository, forceFull: Boolean=false) {
        val owner=repository.state.value.activeID
        require(owner==null || owner.equals(session.userID,true))
        val snapshot=repository.state.value
        val priority=mapOf("profile" to 0,"preferences" to 1,"appearance" to 1,"following" to 2,"post" to 3,"draft" to 3,"comment" to 4,"message" to 5)
        val mutations=if(owner==null)emptyList() else snapshot.outbox.filter { it.owner==owner && (RemoteFeatures.inboxEnabled.value || it.resource !in setOf("message","messageReaction")) }.sortedBy { priority[it.resource] ?: 6 }
        val files=buildSet<String> {
            for(record in mutations) {
                val value=Codec.parseToJsonElement(Base64.decode(record.payload,Base64.DEFAULT).decodeToString()).jsonObject
                listOf("bannerFile","portraitFile","avatarVideoFile","attachmentFile").forEach { value[it]?.jsonPrimitive?.contentOrNull?.let(::add) }
                if(record.resource in setOf("post","draft")) {
                    value["media"]?.jsonArray?.forEach { it.jsonObject["file"]?.jsonPrimitive?.contentOrNull?.let(::add) }
                    value["extras"]?.jsonObject?.get("coverFile")?.jsonPrimitive?.contentOrNull?.let(::add)
                }
            }
        }
        for(name in files){safeFile(name);upload(File(repository.mediaDirectory,name));check(repository.state.value.activeID==owner)}
        for(batch in mutations.chunked(50)) { request("sync","POST",Codec.encodeToString(batch).toByteArray());check(repository.state.value.activeID==owner);repository.acknowledge(batch) }
        val key=owner ?: "guest"
        val full=forceFull || System.currentTimeMillis()-lastFullPull>300000
        var cursor=if(full)0 else repository.state.value.cursors[key] ?: 0
        while(true) {
            val page=decode<SyncPage>(request("sync?after=$cursor"))
            check(repository.state.value.activeID==owner)
            repository.importRemote(page.records,page.cursor,owner)
            if(page.cursor<=cursor)break
            cursor=page.cursor
        }
        if(full)lastFullPull=System.currentTimeMillis()
    }
    suspend fun downloadAsset(name:String,target:File) {
        safeFile(name);KadrHttp.download(session.baseURL.trimEnd('/')+"/assets/"+name,token(),target)
    }
}
