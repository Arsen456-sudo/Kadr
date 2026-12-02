@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class,androidx.compose.foundation.ExperimentalFoundationApi::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import coil3.compose.AsyncImage
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import java.io.File

@Composable fun InboxScreen(vm:KadrViewModel,state:AppState,account:()->Unit,chat:(String)->Unit,search:()->Unit) {
    var section by rememberSaveable{mutableIntStateOf(0)}
    var filter by rememberSaveable{mutableIntStateOf(0)}
    val owner=state.activeID
    val recent=remember(state.messages,owner) { state.messages.filter{it.senderID==owner || it.recipientID==owner}.groupBy{if(it.senderID==owner)it.recipientID else it.senderID} }
    LaunchedEffect(owner){if(owner!=null)vm.messageRevision.map{it}.conflate().collect{try{vm.refreshConversations()}catch(failure:Exception){if(failure is CancellationException)throw failure;vm.reportFailure(failure,"chat.list")}}}
    val top=WindowInsets.statusBars.asPaddingValues().calculateTopPadding()+78.dp
    Box(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.fillMaxSize(),contentPadding=PaddingValues(start=16.dp,end=16.dp,top=top,bottom=108.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            if(owner==null)item{EmptyMessage(L("Твої повідомлення"),L("Увійди, щоб почати розмову."),L("Увійти"),account)}
            else if(section==1) {
                val activity=state.activity.filter{it.recipientID==owner}.sortedByDescending{it.createdAt}
                if(activity.isEmpty())item{EmptyMessage(L("Активності поки немає"),L("Тут зʼявляться підписки, реакції та коментарі."))}
                items(activity,key={it.id}){entry->
                    val actor=state.profiles.find{it.id==entry.actorID}
                    IslandListItem(headlineContent={Text(actor?.let{"@"+it.handle} ?: L("Користувач"))},supportingContent={Text(when(entry.kind){"follow"->L("Підписався на тебе");"like"->L("Уподобав публікацію");else->L("Залишив коментар")})},leadingContent={Icon(if(entry.kind=="like")Icons.Outlined.FavoriteBorder else Icons.Outlined.NotificationsNone,null)},onClick={search()})
                }
            } else {
                val saved=recent[owner].orEmpty().sortedBy{it.createdAt}
                if(filter!=2 || saved.any{it.attachmentFile!=null})item(key="saved") {
                    IslandListItem(headlineContent={Text(L("Збережені повідомлення"),fontWeight=FontWeight.SemiBold)},supportingContent={Text(saved.lastOrNull()?.text ?: L("Нотатки, посилання, фото та файли"),maxLines=1,overflow=TextOverflow.Ellipsis)},leadingContent={FilledTonalIconButton(onClick={chat(owner)},shapes=IconButtonDefaults.shapes()){Icon(Icons.Outlined.BookmarkBorder,null)}},trailingContent={Icon(Icons.Outlined.PushPin,null,Modifier.size(18.dp))},onClick={chat(owner)})
                }
                val rows=recent.filterKeys{it!=owner}.entries.filter{(peer,messages)->filter==0 || filter==1 && peer in state.studio.pinnedChats || filter==2 && messages.any{it.attachmentFile!=null || it.postID!=null}}
                    .sortedWith(compareByDescending<Map.Entry<String,List<Message>>>{it.key in state.studio.pinnedChats}.thenByDescending{it.value.maxOfOrNull{message->message.createdAt}})
                items(rows,key={it.key}){(peer,messages)->
                    val person=state.profiles.find{it.id==peer};val last=messages.maxByOrNull{it.createdAt}
                    IslandListItem(headlineContent={Text(person?.name ?: "@$peer",fontWeight=FontWeight.SemiBold)},supportingContent={Text(state.studio.chatDrafts[peer]?.takeIf{it.isNotBlank()}?.let{L("Чернетка: ")+it} ?: last?.text.orEmpty(),maxLines=2,overflow=TextOverflow.Ellipsis)},leadingContent={AuthorAvatarButton(person){chat(peer)}},trailingContent={if(peer in state.studio.pinnedChats)Icon(Icons.Outlined.PushPin,null,Modifier.size(18.dp))},onClick={chat(peer)})
                }
                if(rows.isEmpty())item{EmptyMessage(L("Почни нову розмову"),L("Знайди користувача, підпишись і натисни «Написати»."),L("Пошук"),search)}
            }
        }
        Box(Modifier.fillMaxWidth().statusBarsPadding()) {
            TopIslandShade()
            Row(Modifier.fillMaxWidth().padding(horizontal=16.dp).height(64.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(10.dp)) {
                ExpandingIslandAction(Icons.Outlined.FilterList,L("Фільтр розмов"),listOf(L("Усі"),L("Закріплені"),L("З медіа")).mapIndexed{index,title->IslandMenuAction(title,if(index==1)Icons.Outlined.PushPin else Icons.Outlined.FilterList){filter=index}})
                Surface(Modifier.weight(1f),shape=MaterialTheme.shapes.extraLarge,color=MaterialTheme.colorScheme.surfaceContainerHigh){Choices(listOf(L("Чати"),L("Активність")),section,{section=it},compact=true)}
                CircleAction(Icons.Outlined.Edit,L("Нова розмова"),search,visualSize=44.dp)
            }
        }
    }
}

@Composable fun ChatScreen(vm:KadrViewModel,state:AppState,peer:String,back:()->Unit,account:()->Unit,profile:(String)->Unit={}) {
    val context=LocalContext.current;val scope=rememberCoroutineScope();val owner=state.activeID;val saved=peer==owner
    val person=state.profiles.find{it.id==peer}
    val field=rememberTextFieldState(state.studio.chatDrafts[peer].orEmpty())
    var reply by remember{mutableStateOf<Message?>(null)}
    var selected by remember{mutableStateOf<Message?>(null)}
    var editing by remember{mutableStateOf<Message?>(null)}
    var sending by remember{mutableStateOf(false)}
    var retryID by remember{mutableStateOf<String?>(null)}
    var retryKey by remember{mutableStateOf("")}
    var voice by remember{mutableStateOf(false)}
    var search by remember{mutableStateOf(false)}
    val query=rememberTextFieldState()
    val prefs=remember{context.getSharedPreferences("chat-wallpapers",0)}
    val wallpaperKey="${owner.orEmpty()}:$peer"
    var wallpaper by remember(wallpaperKey){mutableStateOf(prefs.getString(wallpaperKey,null))}
    val messages=remember(state.messages,owner,peer,query.text.toString()){state.messages.filter{(it.senderID==owner&&it.recipientID==peer)||(it.senderID==peer&&it.recipientID==owner)}.filter{query.text.isEmpty()||it.text.contains(query.text,true)}.sortedBy{it.createdAt}}
    val list=rememberLazyListState()
    LaunchedEffect(peer,owner){
        if(owner!=null)vm.messageRevision.map{it}.conflate().collect{
            try{vm.loadMessages(peer)}catch(failure:Exception){if(failure is CancellationException)throw failure;if(messages.isEmpty())vm.reportFailure(failure,"chat.fetch")}
        }
    }
    LaunchedEffect(peer,owner,"fallback") {
        while(isActive){delay(15000);if(owner!=null)try{vm.loadMessages(peer)}catch(failure:Exception){if(failure is CancellationException)throw failure}}
    }
    LaunchedEffect(messages.lastOrNull()?.id){if(messages.isNotEmpty() && (list.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: Int.MAX_VALUE)>=messages.lastIndex-2)list.animateScrollToItem(messages.lastIndex)}
    DisposableEffect(peer,owner){onDispose{if(vm.repository.ready.value && vm.state.value.activeID==owner)vm.repository.changeStudio{it.copy(chatDrafts=it.chatDrafts+(peer to field.text.toString()))}}}
    fun send(uri:Uri?=null,kind:String?=null,label:String?=null) {
        if(sending)return
        val text=label ?: field.text.toString().trim();if(text.isBlank()||text.length>4000)return
        val key="$text|$uri|$kind|${reply?.id}";val id=if(key==retryKey)retryID ?: newId() else newId();retryID=id;retryKey=key;sending=true
        scope.launch{try{vm.sendMessage(peer,text,id,uri,kind,reply?.id);field.setTextAndPlaceCursorAtEnd("");reply=null;retryID=null}catch(failure:Exception){if(failure is CancellationException)throw failure;vm.reportFailure(failure)}finally{sending=false}}
    }
    val photo=rememberLauncherForActivityResult(ActivityResultContracts.GetContent()){uri->uri?.let{send(it,"photo",L("Фотографія"))}}
    val files=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->uri?.let{send(it,"file",it.lastPathSegment?.substringAfterLast('/') ?: L("Файл"))}}
    val wallPicker=rememberLauncherForActivityResult(ActivityResultContracts.GetContent()){uri->uri?.let{scope.launch{
        val name="chat-wallpaper-${newId()}.jpg";val target=File(vm.repository.mediaDirectory,name)
        try{withContext(Dispatchers.IO){context.contentResolver.openInputStream(it)?.use{input->target.outputStream().use{output->input.copyTo(output)}} ?: error(L("Файл недоступний"))};prefs.edit().putString(wallpaperKey,name).apply();wallpaper=name}
        catch(failure:Exception){if(failure is CancellationException)throw failure;vm.reportFailure(failure)}
    }}}
    fun open(message:Message){if(message.attachmentFile==null)return;scope.launch{try{
        val uri=vm.attachmentUri(message);val mime=android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(File(message.attachmentFile).extension) ?: "application/octet-stream"
        context.startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri,mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }catch(failure:Exception){if(failure is CancellationException)throw failure;vm.reportFailure(failure)}}}
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        wallpaper?.let{AsyncImage(File(vm.repository.mediaDirectory,it),null,Modifier.fillMaxSize(),contentScale=ContentScale.Crop);Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha=.22f)))}
        Column(Modifier.fillMaxSize().statusBarsPadding().imePadding()) {
            FloatingHeader(if(saved)L("Збережені повідомлення") else person?.let{"@"+it.handle} ?: L("Повідомлення"),back){AuthorAvatarButton(person){if(!saved)profile(peer)}}
            if(owner!=null && !saved && peer !in state.following[owner].orEmpty()) {
                Column(Modifier.padding(horizontal=16.dp,vertical=8.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    Text(L("Спочатку підпишись на користувача."),style=MaterialTheme.typography.bodyMedium)
                    ProfileContactActions(vm,state,peer,account,{})
                }
            }
            if(search)OutlinedTextField(state=query,modifier=Modifier.fillMaxWidth().padding(horizontal=16.dp),placeholder={Text(L("Пошук"))},lineLimits=TextFieldLineLimits.SingleLine,shape=MaterialTheme.shapes.extraLarge)
            LazyColumn(Modifier.weight(1f).fillMaxWidth(),state=list,contentPadding=PaddingValues(horizontal=16.dp,vertical=12.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                if(messages.isEmpty())item{EmptyMessage(if(saved)L("Твій особистий чат") else L("Почни розмову з @")+(person?.handle ?: ""),if(saved)L("Нотатки, посилання, фото та файли") else L("Твої повідомлення"))}
                items(messages,key={it.id}){message->
                    val mine=message.senderID==owner
                    Row(Modifier.fillMaxWidth().animateItem(),horizontalArrangement=if(mine)Arrangement.End else Arrangement.Start) {
                        Surface(Modifier.widthIn(max=300.dp).combinedClickable(onClick={open(message)},onLongClick={selected=message}),shape=RoundedCornerShape(topStart=22.dp,topEnd=22.dp,bottomStart=if(mine)22.dp else 6.dp,bottomEnd=if(mine)6.dp else 22.dp),color=if(mine)MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceContainerHigh) {
                            Column(Modifier.padding(14.dp),verticalArrangement=Arrangement.spacedBy(6.dp)) {
                                message.replyTo?.let{id->state.messages.find{it.id==id}?.let{Text("↪ "+it.text.take(80),style=MaterialTheme.typography.labelMedium,color=MaterialTheme.colorScheme.primary)}}
                                if(message.attachmentKind=="photo")AsyncImage(message.attachmentFile?.let{File(vm.repository.mediaDirectory,it).takeIf(File::exists)} ?: message.attachmentRemoteURL,null,Modifier.fillMaxWidth().heightIn(max=280.dp).clip(MaterialTheme.shapes.medium),contentScale=ContentScale.Fit)
                                else if(message.attachmentFile!=null)Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)){Icon(if(message.attachmentKind=="audio")Icons.Outlined.PlayArrow else Icons.Outlined.AttachFile,null);Text(if(message.attachmentKind=="audio")L("Голосове повідомлення") else L("Відкрити файл"),style=MaterialTheme.typography.labelLarge)}
                                SelectionContainer{Text(message.text)}
                                if(message.reactions.isNotEmpty())Text(message.reactions.values.joinToString(" "))
                                Text(android.text.format.DateFormat.getTimeFormat(context).format(java.util.Date(((message.createdAt+978307200)*1000).toLong()))+(if(message.edited)L(" · змінено") else ""),Modifier.align(Alignment.End),style=MaterialTheme.typography.labelSmall,color=MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                }
            }
            reply?.let{Row(Modifier.padding(horizontal=16.dp),verticalAlignment=Alignment.CenterVertically){Text("↪ "+it.text.take(65),Modifier.weight(1f));IconButton(onClick={reply=null},shapes=IconButtonDefaults.shapes()){Icon(Icons.Outlined.Close,L("Скасувати"))}}}
            Row(Modifier.composerShade(MaterialTheme.colorScheme.background).navigationBarsPadding().padding(horizontal=12.dp,vertical=8.dp),verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                ExpandingIslandAction(Icons.Outlined.Add,L("Додати вкладення"),listOf(
                    IslandMenuAction(L("Фотографія"),Icons.Outlined.Photo){photo.launch("image/*")},IslandMenuAction(L("Файл"),Icons.Outlined.AttachFile){files.launch(arrayOf("*/*"))},
                    IslandMenuAction(L("Голосове повідомлення"),Icons.Outlined.Mic){voice=true},IslandMenuAction(L("Шпалери з фото"),Icons.Outlined.Wallpaper){wallPicker.launch("image/*")},
                    IslandMenuAction(L("Пошук"),Icons.Outlined.Search){search=!search},IslandMenuAction(L("Закріпити / відкріпити розмову"),Icons.Outlined.PushPin){vm.act{changeStudio{it.copy(pinnedChats=if(peer in it.pinnedChats)it.pinnedChats-peer else it.pinnedChats+peer)}}}
                ))
                OutlinedTextField(state=field,modifier=Modifier.weight(1f),placeholder={Text(L("Повідомлення"))},lineLimits=TextFieldLineLimits.MultiLine(maxHeightInLines=5),shape=MaterialTheme.shapes.extraLarge,enabled=!sending)
                FilledIconButton(onClick={if(owner==null)account()else send()},modifier=Modifier.size(48.dp),enabled=!sending&&field.text.isNotBlank(),shapes=IconButtonDefaults.shapes()){if(sending)CircularProgressIndicator(Modifier.size(22.dp),strokeWidth=2.dp)else Icon(Icons.AutoMirrored.Outlined.Send,L("Надіслати"))}
            }
        }
    }
    if(voice)VoiceMessageSheet({voice=false}){uri->voice=false;send(uri,"audio",L("Голосове повідомлення"))}
    selected?.let{message->ModalBottomSheet(onDismissRequest={selected=null}){Column(Modifier.fillMaxWidth().padding(16.dp).navigationBarsPadding()){
        ListItem(headlineContent={Text(L("Відповісти"))},leadingContent={Icon(Icons.AutoMirrored.Outlined.Reply,null)},modifier=Modifier.clickable{reply=message;selected=null})
        Row{listOf("❤️","👍","😂","🔥").forEach{emoji->TextButton(onClick={vm.act{editMessage(message,emoji=emoji)};selected=null},shapes=ButtonDefaults.shapes()){Text(emoji)}}}
        if(message.senderID==owner){ListItem(headlineContent={Text(L("Редагувати"))},leadingContent={Icon(Icons.Outlined.Edit,null)},modifier=Modifier.clickable{editing=message;selected=null});ListItem(headlineContent={Text(L("Видалити"))},leadingContent={Icon(Icons.Outlined.DeleteOutline,null)},modifier=Modifier.clickable{vm.act{editMessage(message,delete=true)};selected=null})}
    }}}
    editing?.let{message->val edit=rememberTextFieldState(message.text);AlertDialog(onDismissRequest={editing=null},title={Text(L("Повідомлення"))},text={OutlinedTextField(state=edit)},confirmButton={TextButton(onClick={vm.act{editMessage(message,text=edit.text.toString())};editing=null},shapes=ButtonDefaults.shapes()){Text(L("Зберегти"))}},dismissButton={TextButton(onClick={editing=null},shapes=ButtonDefaults.shapes()){Text(L("Скасувати"))}})}
}
