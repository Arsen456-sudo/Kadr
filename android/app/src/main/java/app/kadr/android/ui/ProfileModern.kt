@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.content.Intent
import android.net.Uri
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import coil3.compose.AsyncImage
import kotlinx.coroutines.CancellationException
import java.io.File

@Composable fun ProfileScreen(vm:KadrViewModel,state:AppState,profileID:String?,onAccount:()->Unit,open:(String)->Unit,onPost:(Post)->Unit,onBack:()->Unit,preview:Boolean=false) {
    Box(Modifier.fillMaxSize()) {
        ProfileBody(vm,state,profileID,onAccount,open,onPost,onBack,preview)
        if(!preview && profileID!=null && profileID!=state.activeID && state.profiles.any{it.id==profileID}) {
            ProfileContactActions(vm,state,profileID,onAccount,{open("chat:$profileID")},Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(horizontal=16.dp,vertical=12.dp))
        }
    }
}

@Composable internal fun ProfileContactActions(vm:KadrViewModel,state:AppState,peer:String,account:()->Unit,message:()->Unit,modifier:Modifier=Modifier) {
    val busy by vm.followingBusy.collectAsStateWithLifecycle()
    val inboxEnabled by vm.inboxEnabled.collectAsStateWithLifecycle()
    val follows=peer in state.following[state.activeID].orEmpty()
    Row(modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(10.dp),verticalAlignment=Alignment.CenterVertically) {
        FilledTonalButton(onClick={if(state.activeID==null)account()else vm.toggleFollow(peer)},enabled=peer !in busy,modifier=Modifier.weight(1f).heightIn(min=50.dp),shapes=ButtonDefaults.shapes()) {
            if(peer in busy)CircularProgressIndicator(Modifier.size(20.dp),strokeWidth=2.dp)
            else {Icon(if(follows)Icons.Outlined.PersonRemove else Icons.Outlined.PersonAdd,null);Spacer(Modifier.width(8.dp));Text(if(follows)L("Стежу")else L("Стежити"))}
        }
        if(follows && inboxEnabled)Button(onClick=message,enabled=peer !in busy,modifier=Modifier.weight(1f).heightIn(min=50.dp),shapes=ButtonDefaults.shapes()) {
            Icon(Icons.Outlined.ChatBubbleOutline,null);Spacer(Modifier.width(8.dp));Text(L("Написати"))
        }
    }
}

@Composable private fun ProfileBody(vm:KadrViewModel,state:AppState,profileID:String?,onAccount:()->Unit,open:(String)->Unit,onPost:(Post)->Unit,onBack:()->Unit,preview:Boolean=false) {
    val ownerRole by RemoteGovernance.role.collectAsState()
    val person=state.profiles.find{it.id==profileID}
    if(person==null){FloatingPage(L("Профіль"),onBack){Box(Modifier.fillMaxSize(),contentAlignment=Alignment.Center){EmptyMessage(L("Твоя історія починається тут"),L("Створи акаунт, щоб додати фото, нікнейм і власні відео."),L("Увійти або створити акаунт"),onAccount)}};return}
    val founder=if(person.id==RemoteGovernance.userID)ownerRole=="owner" else person.accountRole=="owner"
    val baseAppearance=state.studios[person.id]?.appearance ?: Appearance()
    val appearance=if(!preview&&founder)baseAppearance.copy(theme="atmosphere")else baseAppearance
    val revision by vm.mediaRevision.collectAsStateWithLifecycle()
    LaunchedEffect(person.id,person.portraitFile){if(!preview)try{vm.prepareProfileAssets(person)}catch(failure:Exception){if(failure is CancellationException)throw failure}}
    if(appearance.theme!="atmosphere"){LegacyProfileScreen(vm,state,profileID,onAccount,open,onPost,onBack,preview);return}
    val own=person.id==state.activeID
    val context=LocalContext.current
    val photo=person.portraitFile?.let{File(vm.repository.mediaDirectory,it)}?.takeIf{it.exists()}
    val video=person.portraitFile?.substringAfterLast('.')?.lowercase() in listOf("mp4","mov","webm","m4v")
    val bytes=remember(person.avatar,person.avatarRevision){person.avatar?.let{runCatching{Base64.decode(it,Base64.DEFAULT)}.getOrNull()}}
    val background=ProfilePalette(if(video)null else photo,MaterialTheme.colorScheme.background,revision,person.avatar)
    val ink=if(background.luminance()>.55f)Color(0xff16161a)else Color(0xfff6f4f8)
    val scheme=MaterialTheme.colorScheme.copy(background=background,surface=background,onBackground=ink,onSurface=ink,onSurfaceVariant=ink.copy(alpha=.76f),surfaceContainerHigh=lerp(background,ink,.09f),surfaceContainer=lerp(background,ink,.07f))
    var reporting by remember{mutableStateOf(false)}
    if(reporting)ReportContentDialog(vm,"account",person.id){reporting=false}
    var edit by remember{mutableStateOf(false)}
    val picture=rememberLauncherForActivityResult(ActivityResultContracts.GetContent()){uri->uri?.let{vm.act{if(context.contentResolver.getType(it)?.startsWith("video/")==true)setAvatarVideo(it,true)else setPhoto(it)}}}
    val mine=remember(state.posts,person.id,own){state.posts.filter{it.authorID==person.id&&!it.isDraft&&(own||!it.options.onlyMe)}}
    val list=rememberLazyListState()
    MaterialTheme(colorScheme=scheme) {
        BoxWithConstraints(Modifier.fillMaxSize().background(background)) {
            val imageHeight=(maxWidth*1.23f).coerceIn(380.dp,580.dp)
            val threshold=with(LocalDensity.current){(imageHeight-160.dp).toPx()}
            val showEdge by remember{derivedStateOf{list.firstVisibleItemIndex>0||list.firstVisibleItemScrollOffset>threshold}}
            LazyColumn(Modifier.fillMaxSize(),state=list,contentPadding=PaddingValues(bottom=120.dp+WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                item(key="hero") {
                    Box(Modifier.fillMaxWidth()) {
                        Box(Modifier.fillMaxWidth().height(imageHeight)) {
                            if(video&&person.portraitFile!=null) {
                                val item=PostMedia(id=person.id,kind="video",file=person.portraitFile,remoteURL=person.portraitRemoteURL)
                                Video(item,Post(id="portrait-${person.id}",media=listOf(item)),vm.repository,!preview && list.firstVisibleItemIndex==0,true,false,Modifier.matchParentSize()) { if(own)picture.launch("*/*") }
                            } else AsyncImage(photo ?: person.portraitRemoteURL ?: bytes,null,Modifier.matchParentSize(),contentScale=ContentScale.Crop)
                            PortraitBlur(if(video)null else photo,bytes,Modifier.matchParentSize())
                            if(founder)FounderAura(Modifier.matchParentSize())
                            Box(Modifier.matchParentSize().background(Brush.verticalGradient(0f to Color.Transparent,.46f to Color.Transparent,.6f to background.copy(alpha=.06f),.72f to background.copy(alpha=.32f),.84f to background.copy(alpha=.72f),.96f to background.copy(alpha=.97f),1f to background)))
                        }
                        Column(Modifier.fillMaxWidth().padding(top=imageHeight-94.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(8.dp)) {
                            Text(person.name,Modifier.padding(horizontal=24.dp),textAlign=TextAlign.Center,style=MaterialTheme.typography.headlineLarge,fontWeight=FontWeight.Bold)
                            Text("@"+person.handle,style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.SemiBold)
                            if(founder)FounderBadge()
                            if(person.bio.isNotBlank())Text(person.bio,Modifier.padding(horizontal=24.dp),textAlign=TextAlign.Center,color=MaterialTheme.colorScheme.onSurfaceVariant)
                            Row(Modifier.fillMaxWidth().padding(horizontal=20.dp,vertical=8.dp),horizontalArrangement=Arrangement.SpaceEvenly) {
                                listOf(L("Публікації") to mine.size,L("Підписники") to state.following.values.count{person.id in it},L("Підписки") to state.following[person.id].orEmpty().size).forEachIndexed{index,(title,count)->
                                    TextButton(onClick={open(when(index){0->"profile-posts:${person.id}:posts";1->"followers:${person.id}";else->"following:${person.id}"})},modifier=Modifier.weight(1f),shapes=ButtonDefaults.shapes()) { Column(horizontalAlignment=Alignment.CenterHorizontally){Text(java.text.NumberFormat.getIntegerInstance().format(count),style=MaterialTheme.typography.titleLarge,fontWeight=FontWeight.Bold);Text(title,style=MaterialTheme.typography.labelMedium,maxLines=1)} }
                                }
                            }
                            Row(Modifier.fillMaxWidth().padding(horizontal=24.dp,vertical=4.dp),horizontalArrangement=Arrangement.SpaceEvenly) {
                                if(own)ProfileRoundAction(Icons.Outlined.Settings,L("Налаштування")){open("settings")}
                                ProfileRoundAction(Icons.Outlined.Share,L("Поділитися")){if(!preview)context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT,"kadr://profile/${person.handle}"),L("Поділитися")))}
                                Column(horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(8.dp)) {
                                    ExpandingIslandAction(Icons.Outlined.MoreHoriz,L("Ще"),listOf(if(own)IslandMenuAction(L("Вийти з акаунта"),Icons.Outlined.Logout){if(!preview)vm.signOut()}else IslandMenuAction(L("Заблокувати"),Icons.Outlined.Block){vm.act{changeStudio{it.copy(preferences=it.preferences.copy(blocked=it.preferences.blocked+person.id))}};onBack()})+if(!own)listOf(IslandMenuAction(L("Поскаржитися"),Icons.Outlined.Flag){reporting=true})else emptyList(),visualSize=56.dp)
                                    Text(L("Ще"),style=MaterialTheme.typography.labelMedium)
                                }
                            }
                            if(appearance.introduction.isNotBlank())Text(appearance.introduction,Modifier.padding(horizontal=24.dp,vertical=12.dp))
                            appearance.links.forEach{link->if(link.startsWith("https://"))TextButton(onClick={context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse(link)))},shapes=ButtonDefaults.shapes()){Icon(Icons.Outlined.Link,null);Text(link,maxLines=1)}}
                        }
                    }
                }
                val rows=buildList {
                    add(Triple(Icons.Outlined.GridView,L("Усі публікації"),"profile-posts:${person.id}:posts"))
                    add(Triple(Icons.Outlined.BarChart,L("Статистика"),"statistics:${person.id}"))
                    add(Triple(Icons.Outlined.PeopleOutline,L("Підписники"),"followers:${person.id}"))
                    if(own){add(Triple(Icons.Outlined.BookmarkBorder,L("Твоя бібліотека"),"settings/library"));add(Triple(Icons.Outlined.FavoriteBorder,L("Уподобання"),"profile-posts:${person.id}:liked"));add(Triple(Icons.Outlined.ChatBubbleOutline,L("Твої коментарі"),"profile-posts:${person.id}:comments"));add(Triple(Icons.Outlined.Settings,L("Налаштування"),"settings"))}
                }
                itemsIndexed(rows,key={_,row->row.third}){index,(icon,title,target)->
                    Box(Modifier.padding(horizontal=16.dp)) { IslandListItem(index=index,count=rows.size,headlineContent={Text(title)},leadingContent={Icon(icon,null)},trailingContent={Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight,null)},onClick={open(target)}) }
                }
            }
            Box(Modifier.fillMaxWidth().statusBarsPadding()) {
                if(showEdge)TopIslandShade(color=background)
                FloatingHeader(L("Профіль"),if(own)null else onBack,showShade=false){if(own)CircleAction(Icons.Outlined.Edit,L("Редагувати"),{if(!preview)edit=true},visualSize=44.dp,containerColor=scheme.surfaceContainerHigh)}
                if(own)Box(Modifier.align(Alignment.TopStart).padding(start=16.dp,top=10.dp)){CircleAction(Icons.Outlined.QrCode,L("Мій QR-код"),{open("qr:${person.id}")},visualSize=44.dp,containerColor=scheme.surfaceContainerHigh)}
            }
        }
        if(edit)ModalBottomSheet(onDismissRequest={edit=false}){Column(Modifier.padding(16.dp).navigationBarsPadding()) {
            IslandListItem(headlineContent={Text(L("Змінити фото"))},leadingContent={Icon(Icons.Outlined.Photo,null)},onClick={edit=false;picture.launch("image/*")})
            IslandListItem(headlineContent={Text(L("Вибрати відео"))},leadingContent={Icon(Icons.Outlined.VideoLibrary,null)},onClick={edit=false;picture.launch("video/*")})
            IslandListItem(headlineContent={Text(L("Редагувати профіль"))},leadingContent={Icon(Icons.Outlined.Edit,null)},onClick={edit=false;open("settings/profile")})
        }}
    }
}

@Composable private fun ProfileRoundAction(icon:androidx.compose.ui.graphics.vector.ImageVector,title:String,click:()->Unit) {
    Column(Modifier.widthIn(min=72.dp),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(8.dp)) { CircleAction(icon,title,click,visualSize=56.dp);Text(title,style=MaterialTheme.typography.labelMedium,maxLines=2,textAlign=TextAlign.Center) }
}

@Composable fun ProfilePostsScreen(vm:KadrViewModel,state:AppState,id:String,mode:String,back:()->Unit,open:(Post)->Unit) {
    val owner=state.activeID
    val posts=state.posts.filter{!it.isDraft&&(!it.options.onlyMe||it.authorID==owner)}.filter{post->when(mode){"liked"->owner in state.likes[post.id].orEmpty();"saved"->owner in state.bookmarks[post.id].orEmpty();"comments"->state.comments[post.id].orEmpty().any{it.authorID==owner};else->post.authorID==id}}.sortedByDescending{it.createdAt}
    FloatingPage(when(mode){"liked"->L("Уподобання");"saved"->L("Збережені");"comments"->L("Коментарі");else->L("Публікації")},back){padding->
        if(posts.isEmpty())Box(Modifier.fillMaxSize(),contentAlignment=Alignment.Center){EmptyMessage(L("Тут поки немає кадрів"),L("Публікації"))}
        else LazyVerticalGrid(GridCells.Fixed(2),contentPadding=padding,verticalArrangement=Arrangement.spacedBy(8.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)){
            items(posts,key={it.id}){post->Box(Modifier.fillMaxWidth().aspectRatio(1f/1.38f).clip(MaterialTheme.shapes.large).clickable{open(post)}){MediaPoster(post.items[post.options.coverIndex.coerceIn(post.items.indices)],vm.repository,Modifier.matchParentSize());Icon(if(post.photo)Icons.Outlined.PhotoLibrary else Icons.Outlined.PlayArrow,null,Modifier.align(Alignment.BottomStart).padding(10.dp),tint=Color.White)}}
        }
    }
}
