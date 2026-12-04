package app.kadr.android

import kotlinx.serialization.json.*
import android.app.Application
import android.net.Uri
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.kadr.android.data.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import java.io.File

class KadrViewModel(application:Application):AndroidViewModel(application) {
    val repository=LocalRepository(application,viewModelScope)
    val state=repository.state
    val busy=MutableStateFlow(false)
    val authBusy=MutableStateFlow(false)
    val notice=MutableStateFlow<String?>(null)
    val failure=MutableStateFlow<AppFailure?>(null)
    fun reportFailure(error:Throwable,operation:String="app.operation") {
        if(error !is CancellationException)failure.value=AppFailure.wrap(error,operation)
    }
    val authStep=MutableStateFlow("email")
    val authError=MutableStateFlow<String?>(null)
    val lastSync=MutableStateFlow<Long?>(null)
    val lastSyncFailure=MutableStateFlow<AppFailure?>(null)
    private var syncRetryJob:Job?=null
    private var syncFailures=0
    private lateinit var connectivity:ConnectionWatcher
    val messageRevision=MutableStateFlow(0L)
    val inboxEnabled=RemoteFeatures.inboxEnabled
    private var featureJob:Job?=null
    val mediaRevision=MutableStateFlow(0)
    val followingBusy=MutableStateFlow<Set<String>>(emptySet())
    private var changingFollow=false
    private val auth=CloudAuth(SessionVault(application))
    private var remote=RemoteApi(ApiSession(CloudConfig.API,"",""))
    private var syncJob:Job?=null
    private var syncAgain=false
    private var foreground=false
    private val realtime=CloudRealtime(viewModelScope,{auth.accessToken()},changed={sync()},featureChanged={viewModelScope.launch{refreshFeatures()}},messageChanged={messageRevision.value++})
    init {
        RemoteFeatures.restore(application)
        connectivity=ConnectionWatcher(application) { viewModelScope.launch {
            if(foreground){syncRetryJob?.cancel();refreshFeatures();realtime.reconnect();syncJob?.cancelAndJoin();sync()}
        }}
        viewModelScope.launch { inboxEnabled.drop(1).collect{syncJob?.cancelAndJoin();sync()} }
        viewModelScope.launch {
            repository.ready.filter { it }.first();auth.restore();bindAPI()
            if(repository.state.value.cloudMode) {
                val owner=auth.session?.userID
                if(owner==null)repository.bindCloud(null)
                else try { repository.bindCloud(repository.state.value.profiles.firstOrNull{it.id==owner});repository.bindCloud(remote.me());authStep.value="done" }
                catch(failure:HttpFailure){if(failure.status==404){repository.bindCloud(null);authStep.value="profile"}else reportFailure(failure)}
                catch(failure:Exception){if(failure is CancellationException)throw failure}
                sync();if(foreground)realtime.start()
            }
            state.map { it.activeID to it.outbox.hashCode() }.distinctUntilChanged().collect {
                if(state.value.cloudMode && state.value.outbox.any { record->record.owner==state.value.activeID })sync()
            }
        }
    }
    private fun bindAPI() {
        realtime.stop()
        val owner=auth.session?.userID.orEmpty()
        remote=RemoteApi(ApiSession(CloudConfig.API,owner,"")) {
            if(auth.session?.userID.orEmpty()!=owner)throw CancellationException()
            auth.accessToken()
        }
    }
    suspend fun operatorState():JsonObject = Codec.parseToJsonElement(KadrHttp.request(CloudConfig.API+"/operator/state",bearer=auth.accessToken()).decodeToString()).jsonObject
    suspend fun governance(command:JsonObject):JsonObject = Codec.parseToJsonElement(KadrHttp.request(CloudConfig.API+"/governance","POST",command.toString().toByteArray(),bearer=auth.accessToken()).decodeToString()).jsonObject
    private suspend fun refreshFeatures() {
        try{RemoteGovernance.refresh(getApplication(),if(auth.session!=null)auth.accessToken()else "",auth.session?.userID)}catch(e:Exception){if(e is CancellationException)throw e}
        try{RemoteFeatures.refresh(getApplication())}catch(failure:Exception){if(failure is CancellationException)throw failure}
    }
    fun setForeground(active:Boolean) {
        if(active && featureJob?.isActive!=true)featureJob=viewModelScope.launch{while(isActive){refreshFeatures();delay(15000)}}
        if(!active){featureJob?.cancel();featureJob=null;syncRetryJob?.cancel();syncRetryJob=null}
        foreground=active;if(active && state.value.cloudMode){realtime.start();if(repository.ready.value)sync()}else realtime.stop() }
    fun act(operation:suspend LocalRepository.()->Unit) {
        viewModelScope.launch { try{repository.operation()}catch(failure:Exception){if(failure is CancellationException)throw failure;reportFailure(failure)} }
    }
    fun sync(userInitiated:Boolean=false) {
        syncRetryJob?.cancel();syncRetryJob=null
        if(!repository.ready.value || !state.value.cloudMode)return
        if(changingFollow){syncAgain=true;return}
        syncAgain=true;if(syncJob!=null)return
        syncJob=viewModelScope.launch {
            busy.value=true
            try { do { syncAgain=false;delay(350);remote.synchronize(repository);lastSync.value=System.currentTimeMillis();lastSyncFailure.value=null;syncFailures=0 }while(syncAgain) }
            catch(error:Exception){
                if(error is CancellationException)throw error
                val problem=AppFailure.wrap(error,"sync.exchange");lastSyncFailure.value=problem
                if(!problem.retryable || userInitiated)reportFailure(problem)
                if(problem.retryable && foreground) {
                    syncFailures=(syncFailures+1).coerceAtMost(5)
                    syncRetryJob=viewModelScope.launch{delay((1000L shl syncFailures).coerceAtMost(30000)+kotlin.random.Random.nextLong(0,251));sync()}
                }
            }
            finally{busy.value=false;syncJob=null}
        }
    }
    fun requestCode(email:String) { authAction {auth.requestCode(email);authStep.value="code"} }
    fun verifyCode(email:String,code:String) { authAction {
        auth.verify(email,code);bindAPI()
        try{repository.bindCloud(remote.me());authStep.value="done";sync()}
        catch(failure:HttpFailure){if(failure.status==404){repository.bindCloud(null);authStep.value="profile"}else throw failure}
        if(foreground)realtime.start()
    } }
    fun createCloudProfile(handle:String,name:String,bio:String,photo:Uri?) { authAction {
        val owner=checkNotNull(auth.session?.userID)
        val normalized=AccountRules.normalize(handle)
        require(Regex("[a-z0-9._]{3,30}").matches(normalized));require(name.trim().length in 1..80);require(bio.length<=2000)
        val profile=remote.createProfile(Profile(id=owner,handle=normalized,name=name.trim(),bio=bio.trim()))
        repository.bindCloud(profile);photo?.let{repository.setPhoto(it)};authStep.value="done";sync()
    } }
    fun updateProfile(name:String,handle:String,bio:String,completed:()->Unit) { authAction {
        val current=checkNotNull(state.value.active)
        checkNotNull(AccountRules.validate(handle,name,state.value.profiles,current.id).let { if(it==null)true else error(it) })
        val profile=current.copy(name=name.trim(),handle=AccountRules.normalize(handle),bio=bio.take(2000))
        if(state.value.cloudMode){remote.createProfile(profile);repository.acceptProfiles(listOf(remote.me()))}
        else repository.editProfile(name,handle,bio)
        completed()
    } }
    private fun authAction(operation:suspend ()->Unit) {
        if(authBusy.value)return
        viewModelScope.launch { authBusy.value=true;authError.value=null
            try{operation()}catch(failure:Exception){if(failure is CancellationException)throw failure;authError.value=AppFailure.wrap(failure,"auth.session").code;reportFailure(failure,"auth.session")}
            finally{authBusy.value=false}
        }
    }
    fun signOut() { viewModelScope.launch {repository.bindCloud(null);authStep.value="email";syncJob?.cancelAndJoin();realtime.stop();auth.signOut();bindAPI();if(foreground)realtime.start();sync()} }
    fun useLocalMode() {viewModelScope.launch{syncJob?.cancelAndJoin();realtime.stop();repository.useLocalMode()} }
    suspend fun searchUsers(handle:String):List<Profile> {
        if(!state.value.cloudMode)return repository.state.value.profiles.filter{it.handle.contains(handle.removePrefix("@"),true)}
        val result=remote.search(handle);repository.acceptProfiles(result);return result
    }
    suspend fun resolveProfile(handle:String):Profile? = searchUsers(handle).firstOrNull{it.handle.equals(handle.trim().removePrefix("@"),true)}
    suspend fun loadMessages(peer:String) {
        if(!inboxEnabled.value)return
        if(!state.value.cloudMode)return
        val owner=repository.requireAccount();val rows=remote.messages(peer);check(owner==state.value.activeID);repository.acceptMessageWindow(peer,rows)
    }
    suspend fun refreshConversations() {
        if(!inboxEnabled.value)return
        if(!state.value.cloudMode || state.value.activeID==null)return
        val owner=repository.requireAccount();val rows=remote.conversations();check(owner==state.value.activeID)
        repository.acceptProfiles(rows.map{it.profile});repository.acceptConversationSummaries(rows.map{it.lastMessage})
    }
    fun toggleFollow(peer:String) {
        if(changingFollow || peer in followingBusy.value)return
        viewModelScope.launch {
            changingFollow=true;followingBusy.value=followingBusy.value+peer
            try {
                val owner=repository.requireAccount();require(peer!=owner)
                syncJob?.cancelAndJoin();syncJob=null
                val following=peer !in state.value.following[owner].orEmpty()
                if(state.value.cloudMode)remote.follow(peer,following)
                check(owner==state.value.activeID)
                repository.confirmFollowing(peer,following)
            }catch(failure:Exception){if(failure is CancellationException)throw failure;reportFailure(failure)}
            finally{changingFollow=false;followingBusy.value=followingBusy.value-peer;sync()}
        }
    }
    suspend fun sendMessage(peer:String,text:String,id:String,attachment:Uri?=null,kind:String?=null,reply:String?=null,post:String?=null) {
        check(inboxEnabled.value){L("Не вдалося виконати дію.")}
        val owner=repository.requireAccount()
        require(peer==owner || peer in state.value.following[owner].orEmpty()){L("Спочатку підпишись на користувача.")}
        val message=repository.prepareMessage(peer,text,id,attachment,kind,reply,post)
        check(inboxEnabled.value)
        if(state.value.cloudMode) {
            message.attachmentFile?.let{remote.upload(File(repository.mediaDirectory,it))}
            check(owner==state.value.activeID);check(inboxEnabled.value)
            val sent=try{remote.send(peer,message)}catch(failure:HttpFailure){
                if(failure.status==403)throw java.io.IOException(L("Повідомлення для цього користувача недоступні."),failure)
                throw failure
            }
            check(owner==state.value.activeID);repository.acceptMessages(listOf(sent))
        } else {repository.acceptMessages(listOf(message))}
        repository.changeStudio{it.copy(chatDrafts=it.chatDrafts-peer)}
    }
    suspend fun prepareProfileAssets(profile:Profile) {
        val name=profile.portraitFile ?: return
        if(name.substringAfterLast('.').lowercase() in listOf("mp4","mov","m4v","webm"))return
        val file=File(repository.mediaDirectory,name)
        if(!file.exists() && profile.portraitRemoteURL!=null){remote.downloadAsset(name,file);mediaRevision.value++}
    }
    suspend fun cacheOriginals(post:Post) {
        for(item in post.items) {
            if(item.remoteURL!=null) {
                val name=item.file
                require(File(name).name==name && !name.contains(".."))
                val target=File(repository.mediaDirectory,name)
                if(!target.exists())remote.downloadAsset(name,target)
            }
        }
    }
    suspend fun attachmentUri(message:Message):Uri {
        val owner=repository.requireAccount();require(message.senderID==owner || message.recipientID==owner)
        val name=checkNotNull(message.attachmentFile);require(File(name).name==name && !name.contains(".."))
        val target=File(repository.mediaDirectory,name)
        if(!target.exists())remote.downloadAsset(name,target)
        check(owner==state.value.activeID)
        return androidx.core.content.FileProvider.getUriForFile(getApplication(),getApplication<Application>().packageName+".files",target)
    }
    // Compatibility with previously saved local development screens.
    fun connect(url:String,token:String){notice.value=L("Використовуй вхід через електронну пошту.")}
    fun disconnect()=useLocalMode()
    override fun onCleared(){connectivity.close();syncRetryJob?.cancel();realtime.stop();super.onCleared()}
}
