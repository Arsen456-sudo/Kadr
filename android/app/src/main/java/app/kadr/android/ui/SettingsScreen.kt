@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.*
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private data class SettingsLink(val title:String,val detail:String,val icon:ImageVector,val target:String)
private data class SettingsGroup(val title:String,val detail:String,val icon:ImageVector,val links:List<SettingsLink>)
private fun settingsGroups(state:AppState)=listOf(
    SettingsGroup(L("Профіль і оформлення"),L("Стиль, акцент, посилання та QR-код"),Icons.Outlined.AccountCircle,listOf(
        SettingsLink(L("Редагувати профіль"),L("Імʼя, нікнейм та опис"),Icons.Outlined.Edit,"profile"),SettingsLink(L("Фото профілю"),L("Фото та відеоаватарки"),Icons.Outlined.Photo,"avatar"),
        SettingsLink(L("Стиль профілю"),L("Чотири різні оформлення"),Icons.Outlined.Style,"styles"),SettingsLink(L("Акцент застосунку"),L("Колір або відтінок фото"),Icons.Outlined.Palette,"accent"),SettingsLink(L("Знайомство з автором"),L("Опис, посилання та інтереси"),Icons.Outlined.PersonOutline,"editor-appearance"),SettingsLink(L("Мій QR-код"),L("Градієнти, візерунки та поширення"),Icons.Outlined.QrCode,"qr")
    )),
    SettingsGroup(L("Публікації та аналітика"),L("Публікації, чернетки й статистика"),Icons.Outlined.GridView,listOf(SettingsLink(L("Мої публікації"),L("Фото та відео"),Icons.Outlined.VideoLibrary,"posts"),SettingsLink(L("Чернетки"),L("Незавершені публікації"),Icons.Outlined.EditNote,"editor-drafts"),SettingsLink(L("Моя статистика"),L("Дані на цьому пристрої"),Icons.Outlined.BarChart,"statistics"))),
    SettingsGroup(L("Бібліотека"),L("Збережене, колекції та історія переглядів"),Icons.Outlined.Bookmarks,listOf(SettingsLink(L("Збережені"),L("Улюблені публікації"),Icons.Outlined.BookmarkBorder,"saved"),SettingsLink(L("Колекції"),L("Добірки та обкладинки"),Icons.Outlined.CollectionsBookmark,"editor-collections"),SettingsLink(L("Історія переглядів"),L("Переглянуті матеріали"),Icons.Outlined.History,"editor-history"),SettingsLink(L("Продовжити перегляд"),L("Відтворення з місця зупинки"),Icons.Outlined.PlayCircleOutline,"editor-resume"))),
    SettingsGroup(L("Стрічка й відтворення"),L("Інтереси, звук і швидкість відео"),Icons.Outlined.PlayCircleOutline,listOf(SettingsLink(L("Мої інтереси"),L("Теми, які тобі цікаві"),Icons.Outlined.AutoAwesome,"interests"),SettingsLink(L("Відтворення"),L("Звук, швидкість і формат стрічки"),Icons.Outlined.Speed,"playback"))),
    SettingsGroup(L("Приватність і спілкування"),L("Повідомлення, блокування та фільтр слів"),Icons.Outlined.PrivacyTip,listOf(SettingsLink(L("Повідомлення"),L("Хто може починати чат"),Icons.Outlined.ChatBubbleOutline,"privacy"),SettingsLink(L("Заблоковані користувачі"),L("Керування доступом"),Icons.Outlined.Block,"blocked"),SettingsLink(L("Фільтр слів у коментарях"),L("Приховані слова та фрази"),Icons.Outlined.FilterAlt,"words"))),
    SettingsGroup(L("Дані й синхронізація"),L("З’єднання, кеш і локальні резервні копії"),Icons.Outlined.CloudSync,listOf(SettingsLink(L("Синхронізація"),L("Сервер, сховище та стан з’єднання"),Icons.Outlined.CloudSync,"sync"),SettingsLink(L("Кеш"),L("Медіа та тимчасові файли"),Icons.Outlined.Storage,"cache"),SettingsLink(L("Резервна копія"),L("Експорт і відновлення локального режиму"),Icons.Outlined.Backup,"backup"))),
    SettingsGroup(L("Застосунок"),L("Тактильні відгуки, доступність та оновлення"),Icons.Outlined.Settings,listOf(SettingsLink(L("Мова застосунку"),L("Мова пристрою"),Icons.Outlined.Language,"language"),SettingsLink(L("Тактильні відгуки"),L("Взаємодія з кнопками"),Icons.Outlined.TouchApp,"haptics"),SettingsLink(L("Доступність"),L("Системні налаштування Android"),Icons.Outlined.AccessibilityNew,"accessibility"),SettingsLink(L("Оновлення"),L("Що нового в Кадрі"),Icons.Outlined.SystemUpdate,"updates")))
)

@Composable fun SettingsScreen(vm:KadrViewModel,state:AppState,back:()->Unit,open:(String)->Unit={}) {
    val query=rememberTextFieldState()
    val groups=settingsGroups(state)
    val term=query.text.toString().trim()
    FloatingPage(L("Налаштування"),back){padding->LazyColumn(Modifier.fillMaxSize(),contentPadding=padding,verticalArrangement=Arrangement.spacedBy(8.dp)){
        item { IslandListItem(headlineContent={Text(L("Акаунт і модерація"))},leadingContent={Icon(Icons.Outlined.AdminPanelSettings,null)},onClick={open("settings/governance")}) }
        item { OutlinedTextField(state=query,modifier=Modifier.fillMaxWidth().padding(bottom=12.dp),placeholder={Text(L("Знайти функцію або налаштування"))},leadingIcon={Icon(Icons.Outlined.Search,null)},shape=MaterialTheme.shapes.extraLarge) }
        if(term.isBlank())itemsIndexed(groups,key={_,group->group.title}){index,group->IslandListItem(index=index,count=groups.size,headlineContent={Text(group.title)},supportingContent={Text(group.detail)},leadingContent={Icon(group.icon,null)},onClick={open("settings/group-${index}")})}
        else {
            val results=groups.flatMap{group->group.links.filter{it.title.contains(term,true)||it.detail.contains(term,true)||group.title.contains(term,true)}}
            if(results.isEmpty())item{EmptyMessage(L("Нічого не знайдено"),L("Спробуй інший запит"))}
            itemsIndexed(results,key={_,link->link.target}){index,link->SettingsRow(link,index,results.size){open("settings/${link.target}")}}
        }
    }}
}
@Composable private fun SettingsRow(link:SettingsLink,index:Int,count:Int,click:()->Unit) {
    IslandListItem(index=index,count=count,headlineContent={Text(link.title)},supportingContent={Text(link.detail)},leadingContent={Icon(link.icon,null,tint=MaterialTheme.colorScheme.primary)},onClick=click)
}

@Composable fun SettingsDetails(vm:KadrViewModel,state:AppState,page:String,back:()->Unit,open:(String)->Unit,post:(Post)->Unit) {
    val context=LocalContext.current
    val cacheBytes by produceState(0L){value=withContext(Dispatchers.IO){context.cacheDir.walkTopDown().filter{it.isFile}.sumOf{it.length()}}}
    val runtime by RemoteGovernance.runtime.collectAsStateWithLifecycle()
    val busy by vm.busy.collectAsStateWithLifecycle()
    val lastSync by vm.lastSync.collectAsStateWithLifecycle()
    val groups=settingsGroups(state)
    if(page.startsWith("group-")){val group=groups.getOrNull(page.substringAfter('-').toIntOrNull() ?: -1) ?: return
        FloatingPage(group.title,back){padding->LazyColumn(contentPadding=padding,verticalArrangement=Arrangement.spacedBy(ListItemDefaults.SegmentedGap)){itemsIndexed(group.links,key={_,link->link.target}){index,link->SettingsRow(link,index,group.links.size){open("settings/${link.target}")}}}};return}
    if(page=="styles"){ProfileStyleScreen(vm,state,back);return}
    if(page=="updates"){UpdatesScreen(back);return}
    if(page=="statistics"){StatisticsScreen(vm,state,state.activeID,back);return}
    if(page in listOf("posts","saved","liked","comments")){ProfilePostsScreen(vm,state,state.activeID.orEmpty(),page,back,post);return}
    if(page=="library"){SettingsDetails(vm,state,"group-2",back,open,post);return}
    if(page=="qr"){QrScreen(vm,state,state.active,back){open("profile:$it")};return}
    if(page.startsWith("editor-")){StudioScreen(vm,state,open,back,post,page.removePrefix("editor-"));return}
    if(page=="profile"){FloatingPage(L("Редагувати профіль"),back){padding->Box(Modifier.fillMaxSize().padding(padding)){AccountDialog(vm,state,back,edit=true)}};return}
    val title=groups.flatMap{it.links}.find{it.target==page}?.title ?: L("Налаштування")
    val words=rememberTextFieldState(state.studio.preferences.mutedWords.joinToString(", "))
    var restore by remember{mutableStateOf<Uri?>(null)}
    val export=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")){uri->uri?.let{vm.act{check(!this.state.value.cloudMode);withContext(Dispatchers.IO){context.contentResolver.openOutputStream(it)?.use{output->writeBackup(output)} ?: error(L("Файл недоступний"))}}}}
    val import=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){restore=it}
    val avatar=rememberLauncherForActivityResult(ActivityResultContracts.GetContent()){uri->uri?.let{vm.act{if(context.contentResolver.getType(it)?.startsWith("video/")==true)setAvatarVideo(it,true)else setPhoto(it)}}}
    FloatingPage(title,back){padding->LazyColumn(Modifier.fillMaxSize(),contentPadding=padding,verticalArrangement=Arrangement.spacedBy(10.dp)){
        when(page){
            "avatar"->{item{Text(L("Обирай фото або відео. Відео зберігається без перекодування й обмеження тривалості."))};item{IslandListItem(headlineContent={Text(L("Вибрати фото"))},leadingContent={Icon(Icons.Outlined.Photo,null)},onClick={avatar.launch("image/*")})};item{IslandListItem(headlineContent={Text(L("Вибрати відео"))},leadingContent={Icon(Icons.Outlined.VideoLibrary,null)},onClick={avatar.launch("video/*")})}}
            "accent"->{item{Text(L("Акцент застосунку"),style=MaterialTheme.typography.titleLarge)};item{Choices(listOf(L("Фіксований акцент"),L("Колір фону профілю")),if(state.studio.appearance.accentMode=="profile")1 else 0,{index->vm.act{changeStudio{it.copy(appearance=it.appearance.copy(accentMode=if(index==1)"profile"else "fixed"))}}},Modifier.fillMaxWidth())};items(listOf("peach" to L("Персиковий"),"mint" to L("Мʼятний"),"violet" to L("Фіолетовий"),"blue" to L("Синій"),"rose" to L("Рожевий")).filter{RemoteGovernance.allowed("accent",it.first,runtime)}){(key,name)->IslandListItem(headlineContent={Text(name)},trailingContent={RadioButton(state.studio.appearance.accent==key,onClick=null)},onClick={vm.act{changeStudio{it.copy(appearance=it.appearance.copy(accent=key,accentMode="fixed"))}}})}}
            "playback"->{item{SettingSwitch(L("Автоматичний звук"),state.studio.preferences.autoSound){value->vm.act{changeStudio{it.copy(preferences=it.preferences.copy(autoSound=value))}}}};item{Text(L("Швидкість відео"));Choices(listOf("0.5×","0.75×","1×","1.25×","1.5×","2×"),listOf(.5f,.75f,1f,1.25f,1.5f,2f).indexOf(state.studio.preferences.playbackRate).coerceAtLeast(0),{index->vm.act{changeStudio{it.copy(preferences=it.preferences.copy(playbackRate=listOf(.5f,.75f,1f,1.25f,1.5f,2f)[index]))}}},Modifier.fillMaxWidth())};item{Text(L("Тип публікацій"));Choices(listOf(L("Усі"),L("Відео"),L("Фото")),listOf("all","video","photo").indexOf(state.studio.preferences.mediaFilter).coerceAtLeast(0),{index->vm.act{changeStudio{it.copy(preferences=it.preferences.copy(mediaFilter=listOf("all","video","photo")[index]))}}},Modifier.fillMaxWidth())}}
            "privacy"->{item{Text(L("Хто може починати чат"),style=MaterialTheme.typography.titleMedium)};item{Choices(listOf(L("Підписки"),L("Усі"),L("Ніхто")),listOf("following","everyone","nobody").indexOf(state.studio.preferences.messagePermission).coerceAtLeast(0),{index->vm.act{changeStudio{it.copy(preferences=it.preferences.copy(messagePermission=listOf("following","everyone","nobody")[index]))}}},Modifier.fillMaxWidth())}}
            "words"->{item{OutlinedTextField(state=words,label={Text(L("Слова через кому"))},modifier=Modifier.fillMaxWidth(),shape=MaterialTheme.shapes.large)};item{Button(onClick={vm.act{changeStudio{it.copy(preferences=it.preferences.copy(mutedWords=words.text.toString().split(',').map(String::trim).filter(String::isNotBlank)))}}},shapes=ButtonDefaults.shapes()){Text(L("Зберегти"))}}}
            "blocked"->{val people=state.profiles.filter{it.id in state.studio.preferences.blocked};if(people.isEmpty())item{EmptyMessage(L("Нічого не знайдено"),L("Заблоковані користувачі"))};items(people,key={it.id}){person->IslandListItem(headlineContent={Text("@"+person.handle)},trailingContent={Text(L("Розблокувати"))},onClick={vm.act{changeStudio{it.copy(preferences=it.preferences.copy(blocked=it.preferences.blocked-person.id))}}})}}
            "interests"->items(listOf("подорожі","музика","спорт","кіно","мистецтво","технології","природа","їжа","ігри","гумор")){tag->IslandListItem(headlineContent={Text(L(tag))},trailingContent={Checkbox(tag in state.studio.appearance.interests,null)},onClick={vm.act{changeStudio{account->val selected=tag in account.appearance.interests;account.copy(appearance=account.appearance.copy(interests=if(selected)account.appearance.interests-tag else account.appearance.interests+tag),preferences=account.preferences.copy(preferredTags=if(selected)account.preferences.preferredTags-tag else account.preferences.preferredTags+tag))}}})}
            "haptics"->item{SettingSwitch(L("Тактильні відгуки"),state.studio.preferences.haptics){value->vm.act{changeStudio{it.copy(preferences=it.preferences.copy(haptics=value))}}}}
            "sync"->{item{IslandListItem(headlineContent={Text(if(state.cloudMode)L("Серверний акаунт") else L("Локальний режим"))},supportingContent={Text(state.active?.let{"@"+it.handle} ?: L("Перегляд без входу"))},leadingContent={Icon(Icons.Outlined.CloudDone,null)},onClick={})};item{Text(lastSync?.let{java.text.DateFormat.getDateTimeInstance().format(java.util.Date(it))} ?: L("Ще не завершена"))};item{Text(L("Незавершені зміни: ")+state.outbox.count{it.owner==state.activeID})};item{Button(onClick={vm.sync(true)},enabled=!busy&&state.cloudMode,modifier=Modifier.fillMaxWidth(),shapes=ButtonDefaults.shapes()){if(busy)CircularProgressIndicator(Modifier.size(20.dp),strokeWidth=2.dp)else Text(L("Повторити синхронізацію"))}};item{TextButton(onClick={vm.useLocalMode()},shapes=ButtonDefaults.shapes()){Text(L("Локальний режим"))}}}
            "cache"->{item{Text(android.text.format.Formatter.formatFileSize(context,cacheBytes))};item{Button(onClick={vm.act{withContext(Dispatchers.IO){context.cacheDir.listFiles().orEmpty().filter{it.isFile}.forEach{it.delete()}};vm.notice.value=L("Кеш очищено")}},shapes=ButtonDefaults.shapes()){Text(L("Очистити кеш"))}}}
            "backup"->{item{Text(if(state.cloudMode)L("Для серверного акаунта використовуй синхронізацію. Експорт спільного кешу кількох акаунтів вимкнений.") else L("Локальні дані та оригінали медіа"))};item{Button(onClick={export.launch("Kadr-backup.zip")},enabled=!state.cloudMode,shapes=ButtonDefaults.shapes()){Text(L("Резервна копія"))}};item{OutlinedButton(onClick={import.launch(arrayOf("application/zip","application/octet-stream"))},enabled=!state.cloudMode,shapes=ButtonDefaults.shapes()){Text(L("Відновити резервну копію"))}}}
            "language"->item{IslandListItem(headlineContent={Text(L("Мова застосунку"))},supportingContent={Text(java.util.Locale.getDefault().displayName)},leadingContent={Icon(Icons.Outlined.Language,null)},onClick={context.startActivity(Intent(if(android.os.Build.VERSION.SDK_INT>=33)Settings.ACTION_APP_LOCALE_SETTINGS else Settings.ACTION_APPLICATION_DETAILS_SETTINGS,Uri.parse("package:"+context.packageName)))})}
            "accessibility"->item{IslandListItem(headlineContent={Text(L("Доступність"))},supportingContent={Text(L("Розмір тексту, рух, контраст і читання екрана"))},leadingContent={Icon(Icons.Outlined.AccessibilityNew,null)},onClick={context.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))})}
        }
    }}
    restore?.let{uri->AlertDialog(onDismissRequest={restore=null},title={Text(L("Відновити резервну копію?"))},text={Text(L("Поточні профілі й публікації будуть замінені даними з копії."))},confirmButton={TextButton(onClick={restore=null;vm.act{check(!this.state.value.cloudMode);context.contentResolver.openInputStream(uri)?.use{restoreBackup(it)} ?: error(L("Копія недоступна"))}},shapes=ButtonDefaults.shapes()){Text(L("Відновити"))}},dismissButton={TextButton(onClick={restore=null},shapes=ButtonDefaults.shapes()){Text(L("Скасувати"))}})}
}
