@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import app.kadr.android.data.Collection as SavedCollection
import kotlinx.coroutines.delay

@Composable fun PublishScreen(vm: KadrViewModel, state: AppState, postID: String, back: () -> Unit) {
    val existing = state.posts.find { it.id == postID }
    var draft by remember(postID) { mutableStateOf(existing ?: Post(authorID = state.activeID, isDraft = true)) }
    var published by remember { mutableStateOf(false) }
    var importing by remember { mutableStateOf(false) }
    var start by rememberSaveable { mutableStateOf(draft.extras.trimStart.toString()) }
    var end by rememberSaveable { mutableStateOf(draft.extras.trimEnd?.toString().orEmpty()) }
    var cover by rememberSaveable { mutableStateOf(draft.extras.coverTime.toString()) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia()) { uris ->
        if (uris.isNotEmpty()) { importing = true; vm.act { try { val added = importMedia(uris); draft = draft.copy(media = draft.media + added) } finally { importing = false } } }
    }
    LaunchedEffect(draft) { if (!published && draft.media.isNotEmpty() && existing?.isDraft != false) { delay(600); vm.act { if (!published) publish(draft.copy(isDraft = true)) } } }
    DisposableEffect(Unit) { onDispose { if (!published && draft.media.isNotEmpty() && existing?.isDraft != false && vm.repository.state.value.activeID == draft.authorID) vm.repository.publish(draft.copy(isDraft = true)) } }
    FloatingPage(if (existing?.isDraft == false) L("Редагувати кадр") else L("Новий кадр"), back) { pageInsets ->
        Box(Modifier.fillMaxSize().imePadding()) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = pageInsets.calculateTopPadding(), bottom = pageInsets.calculateBottomPadding() + 80.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            item {
                Text(L("Поділись своїм поглядом"), style = MaterialTheme.typography.headlineMedium)
                Text(L("Фото, відео чи ціла історія — оригінали зберігаються без стискання."), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            item { FilledTonalButton(onClick = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo)) }, modifier = Modifier.fillMaxWidth(), enabled = !importing, shapes = ButtonDefaults.shapes(), border = islandRim()) { Icon(Icons.Outlined.AddPhotoAlternate, null); Spacer(Modifier.width(8.dp)); Text(if (importing) L("Додаю оригінали…") else L("Додати фото або відео")) } }
            itemsIndexed(draft.media, key = { _, media -> media.id }) { index, media ->
                OutlinedCard {
                    Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        MediaPoster(media, vm.repository, Modifier.size(76.dp))
                        Column(Modifier.weight(1f).padding(start = 12.dp)) {
                            Text("${index + 1}. ${if (media.kind == "photo") L("Фото") else L("Відео")}", style = MaterialTheme.typography.titleSmall)
                            TextButton(onClick = { draft = draft.copy(options = draft.options.copy(coverIndex = index)) }, shapes = ButtonDefaults.shapes()) { Text(if (draft.options.coverIndex == index) L("✓ Обкладинка") else L("Зробити обкладинкою")) }
                        }
                        IconButton(onClick = { if (index > 0) { val items = draft.media.toMutableList(); java.util.Collections.swap(items, index, index - 1); draft = draft.copy(media = items) } }, enabled = index > 0, shapes = IconButtonDefaults.shapes()) { Icon(Icons.Outlined.KeyboardArrowUp, L("Перемістити вище")) }
                        IconButton(onClick = { draft = draft.copy(media = draft.media.filterNot { it.id == media.id }, options = draft.options.copy(coverIndex = 0)) }, shapes = IconButtonDefaults.shapes()) { Icon(Icons.Outlined.Close, L("Прибрати")) }
                    }
                    if (media.kind == "photo") OutlinedTextField(draft.extras.photoCaptions[index.toString()].orEmpty(), { text -> draft = draft.copy(extras = draft.extras.copy(photoCaptions = draft.extras.photoCaptions + (index.toString() to text))) }, Modifier.fillMaxWidth().padding(12.dp), label = { Text(L("Підпис до фото")) })
                }
            }
            item { OutlinedTextField(draft.caption, { draft = draft.copy(caption = it) }, Modifier.fillMaxWidth(), label = { Text(L("Опис кадру")) }, minLines = 3, maxLines = 8) }
            item { OutlinedTextField(draft.options.tags, { draft = draft.copy(options = draft.options.copy(tags = it)) }, Modifier.fillMaxWidth(), label = { Text(L("#Теги")) }) }
            item { OutlinedTextField(draft.options.location, { draft = draft.copy(options = draft.options.copy(location = it)) }, Modifier.fillMaxWidth(), label = { Text(L("Місце")) }) }
            if (draft.media.all { it.kind == "photo" } && draft.media.size > 1) item {
                Choices(listOf(L("Альбом"), L("Колаж")), if (draft.extras.albumLayout == "collage") 1 else 0, { draft = draft.copy(extras = draft.extras.copy(albumLayout = if (it == 1) "collage" else "pages")) }, Modifier.fillMaxWidth())
            }
            if (draft.media.firstOrNull()?.kind == "video") item {
                Text(L("Недеструктивне обрізання"), style = MaterialTheme.typography.titleMedium)
                OutlinedTextField(start, { start = it }, Modifier.fillMaxWidth(), label = { Text(L("Початок, секунди")) })
                OutlinedTextField(end, { end = it }, Modifier.fillMaxWidth(), label = { Text(L("Кінець, секунди (необовʼязково)")) })
                OutlinedTextField(cover, { cover = it }, Modifier.fillMaxWidth(), label = { Text(L("Кадр обкладинки, секунди")) })
            }
            item { SettingSwitch(L("Дозволити коментарі"), draft.options.allowsComments) { draft = draft.copy(options = draft.options.copy(allowsComments = it)) } }
            item { SettingSwitch(L("Видно тільки мені"), draft.options.onlyMe) { draft = draft.copy(options = draft.options.copy(onlyMe = it)) } }
            item { SettingSwitch(L("Приховати кількість уподобань"), draft.extras.hideLikeCount) { draft = draft.copy(extras = draft.extras.copy(hideLikeCount = it)) } }
            item { Text(L("Чернетка зберігається автоматично на цьому пристрої."), style = MaterialTheme.typography.bodySmall) }
        }
        BottomIslandShade(Modifier.align(Alignment.BottomCenter), controlHeight = 64.dp)
        Button(onClick = { vm.act {
            val from = app.kadr.android.L10n.decimal(start) ?: error(L("Некоректний початок відео"))
            val until = if (end.isBlank()) null else app.kadr.android.L10n.decimal(end) ?: error(L("Некоректний кінець відео"))
            val poster = app.kadr.android.L10n.decimal(cover) ?: error(L("Некоректний час обкладинки"))
            require(from.isFinite() && from >= 0 && poster.isFinite() && poster >= 0 && (until == null || (until.isFinite() && until > from))) { L("Перевір діапазон відео.") }
            publish(draft.copy(isDraft = false, extras = draft.extras.copy(trimStart = from, trimEnd = until, coverTime = poster)))
            published = true; back()
        } }, modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding().padding(16.dp), enabled = draft.media.isNotEmpty() && !importing, shapes = ButtonDefaults.shapes(), border = islandRim()) { Text(if (existing?.isDraft == false) L("Зберегти зміни") else L("Опублікувати")) }
        }
    }
}

@Composable fun SettingSwitch(title: String, checked: Boolean, changed: (Boolean) -> Unit) {
    SegmentedListItem(onClick = { changed(!checked) }, shapes = ListItemDefaults.segmentedShapes(0, 1), trailingContent = { Switch(checked, null) }) { Text(title) }
}

@Composable fun StudioScreen(vm: KadrViewModel, state: AppState, open: (String) -> Unit, back: () -> Unit, post: (Post) -> Unit, initialPage: String = "home") {
    var page by rememberSaveable(initialPage) { mutableStateOf(initialPage) }
    var value by rememberSaveable { mutableStateOf("") }
    var createCollection by remember { mutableStateOf(false) }
    var selectedCollection by remember { mutableStateOf<SavedCollection?>(null) }
    FloatingPage(if (page == "home") L("Студія") else when (page) { "drafts" -> L("Чернетки"); "history" -> L("Історія"); "collections" -> L("Колекції"); else -> L("Оформлення") }, { if (page == initialPage) back() else page = initialPage }) { pageInsets ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = pageInsets, verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
            if (page == "home") {
                item { Text(L("Місце для твоїх ідей"), style = MaterialTheme.typography.headlineMedium, modifier = Modifier.padding(12.dp)) }
                listOf(L("Оформлення профілю") to "appearance", L("Чернетки") to "drafts", L("Колекції") to "collections", L("Історія переглядів") to "history").forEachIndexed { index, (title, route) -> item { IslandListItem(index = index, count = 6, headlineContent = { Text(title) }, leadingContent = { Icon(when (route) { "appearance" -> Icons.Outlined.Palette; "drafts" -> Icons.Outlined.EditNote; "collections" -> Icons.Outlined.CollectionsBookmark; else -> Icons.Outlined.History }, null) }, onClick = { page = route }) } }
                item { IslandListItem(index = 4, count = 6, headlineContent = { Text(L("Налаштування")) }, leadingContent = { Icon(Icons.Outlined.Settings, null) }, onClick = { open("settings") }) }
                item { IslandListItem(index = 5, count = 6, headlineContent = { Text(L("QR-код профілю")) }, leadingContent = { Icon(Icons.Outlined.QrCode, null) }, onClick = { state.activeID?.let { open("qr:$it") } }) }
            } else if (page == "appearance") {
                item { Text(L("Акцентний колір"), style = MaterialTheme.typography.titleMedium) }
                itemsIndexed(listOf("peach", "mint", "violet", "blue", "rose")) { _, accent -> FilterChip(selected = state.studio.appearance.accent == accent, onClick = { vm.act { changeStudio { it.copy(appearance = it.appearance.copy(accent = accent)) } } }, label = { Text(mapOf("peach" to L("Персиковий"), "mint" to L("Мʼятний"), "violet" to L("Фіолетовий"), "blue" to L("Блакитний"), "rose" to L("Рожевий")).getValue(accent)) }) }
                item {
                    var intro by remember { mutableStateOf(state.studio.appearance.introduction) }
                    OutlinedTextField(intro, { intro = it }, Modifier.fillMaxWidth(), label = { Text(L("Закріплене знайомство")) })
                    TextButton(onClick = { vm.act { changeStudio { it.copy(appearance = it.appearance.copy(introduction = intro)) } } }, shapes = ButtonDefaults.shapes()) { Text(L("Зберегти знайомство")) }
                }
                item {
                    var links by remember { mutableStateOf(state.studio.appearance.links.joinToString(" ")) }
                    OutlinedTextField(links, { links = it }, Modifier.fillMaxWidth(), label = { Text(L("HTTPS-посилання через пробіл")) })
                    TextButton(onClick = { vm.act { val urls = links.split(Regex("\\s+")).filter { it.startsWith("https://") }; changeStudio { it.copy(appearance = it.appearance.copy(links = urls)) } } }, shapes = ButtonDefaults.shapes()) { Text(L("Зберегти посилання")) }
                }
                item { Text(L("Закріпити до трьох публікацій"), style = MaterialTheme.typography.titleMedium) }
                itemsIndexed(state.posts.filter { it.authorID == state.activeID && !it.isDraft }, key = { _, it -> it.id }) { _, item -> FilterChip(selected = item.id in state.studio.appearance.pinnedPosts, onClick = { vm.act { changeStudio { val pins = it.appearance.pinnedPosts; it.copy(appearance = it.appearance.copy(pinnedPosts = if (item.id in pins) pins - item.id else (pins + item.id).take(3))) } } }, label = { Text(item.caption.ifBlank { L("Кадр") }.take(50)) }) }
            } else if (page == "drafts") {
                val drafts = state.posts.filter { it.authorID == state.activeID && it.isDraft }
                if (drafts.isEmpty()) item { EmptyMessage(L("Ідеї ще попереду"), L("Почни створювати кадр — він автоматично зʼявиться тут.")) }
                itemsIndexed(drafts, key = { _, it -> it.id }) { _, draft -> IslandListItem(headlineContent = { Text(draft.caption.ifBlank { L("Чернетка") }) }, supportingContent = { Text(L("%1\$@ медіафайлів", draft.media.size)) }, onClick = { open("publish:${draft.id}") }) }
            } else if (page in listOf("history", "resume")) {
                item { TextButton(onClick = { vm.act { changeStudio { it.copy(watches = emptyMap()) } } }, shapes = ButtonDefaults.shapes()) { Text(L("Очистити історію")) } }
                itemsIndexed(state.studio.watches.values.filter { page != "resume" || (it.duration > 0 && it.seconds / it.duration < .9) }.sortedByDescending { it.updatedAt }) { _, watch -> (state.posts + AppState.samples).find { it.id == watch.postID }?.let { item -> IslandListItem(headlineContent = { Text(item.caption) }, supportingContent = { Text(L("%1\$@ с переглянуто", watch.seconds.toInt())) }, onClick = { post(item) }) } }
            } else if (page == "collections") {
                item { Button(onClick = { value = ""; createCollection = true }, shapes = ButtonDefaults.shapes(), border = islandRim()) { Icon(Icons.Outlined.Add, null); Text(L("Створити колекцію")) } }
                itemsIndexed(state.studio.collections, key = { _, it -> it.id }) { _, collection -> IslandListItem(headlineContent = { Text(collection.title) }, supportingContent = { Text(L("%1\$@ кадрів", collection.posts.size)) }, onClick = { selectedCollection = collection }) }
            }
        }
    }
    if (createCollection) AlertDialog(onDismissRequest = { createCollection = false }, title = { Text(L("Нова колекція")) }, text = { OutlinedTextField(value, { value = it }, label = { Text(L("Назва")) }) }, confirmButton = { TextButton(onClick = { vm.act { changeStudio { it.copy(collections = it.collections + SavedCollection(title = value.trim())) }; createCollection = false } }, enabled = value.isNotBlank(), shapes = ButtonDefaults.shapes()) { Text(L("Створити")) } }, dismissButton = { TextButton(onClick = { createCollection = false }, shapes = ButtonDefaults.shapes()) { Text(L("Скасувати")) } })
    selectedCollection?.let { collection -> ModalBottomSheet(onDismissRequest = { selectedCollection = null }) {
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
            item { Text(collection.title, style = MaterialTheme.typography.titleLarge); Text(L("Оберіть збережені кадри для колекції"), style = MaterialTheme.typography.bodySmall) }
            itemsIndexed((state.posts + AppState.samples).filter { state.activeID in state.bookmarks[it.id].orEmpty() }) { _, item ->
                val checked = item.id in (state.studio.collections.find { it.id == collection.id }?.posts.orEmpty())
                IslandListItem(headlineContent = { Text(item.caption.ifBlank { L("Кадр") }) }, trailingContent = { Checkbox(checked, { vm.act { changeStudio { it.copy(collections = it.collections.map { saved -> if (saved.id == collection.id) saved.copy(posts = if (checked) saved.posts - item.id else saved.posts + item.id) else saved }) } } }) }, onClick = { post(item) })
            }
            item { TextButton(onClick = { vm.act { changeStudio { it.copy(collections = it.collections.filterNot { it.id == collection.id }) } }; selectedCollection = null }, shapes = ButtonDefaults.shapes()) { Text(L("Видалити колекцію")) } }
        }
    } }
}
