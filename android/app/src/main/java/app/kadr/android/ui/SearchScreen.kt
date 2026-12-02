@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.util.Base64
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import coil3.compose.AsyncImage
import kotlinx.coroutines.delay
import java.util.Locale

@Composable fun SearchScreen(vm: KadrViewModel, state: AppState, back: () -> Unit, profile: (String) -> Unit, post: (Post) -> Unit, allowedIDs: Set<String>? = null, title: String = L("Пошук")) {
    val input = rememberTextFieldState()
    val typed = input.text.toString()
    var query by rememberSaveable { mutableStateOf("") }
    var category by rememberSaveable { mutableIntStateOf(0) }
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    LaunchedEffect(typed) { delay(120); query = typed }
    val term = query.trim().removePrefix("@").removePrefix("#").lowercase(Locale.ROOT)
    LaunchedEffect(term,state.cloudMode) {
        if(state.cloudMode)try{delay(180);vm.searchUsers(term)}catch(failure:Exception){if(failure is kotlinx.coroutines.CancellationException)throw failure;vm.notice.value=failure.localizedMessage}
    }
    val preferences = state.studio.preferences
    val visiblePosts = remember(state.posts, state.activeID, preferences) {
        (state.posts.filter { !state.cloudMode || it.id in state.serverPostIDs } + if(state.cloudMode)emptyList()else AppState.samples).distinctBy(Post::id).filter {
            !it.isDraft && (!it.options.onlyMe || it.authorID == state.activeID) &&
                it.id !in preferences.hiddenPosts && it.authorID !in preferences.blocked && it.authorID !in preferences.hiddenAuthors &&
                preferences.mutedWords.none { word -> word.isNotBlank() && it.caption.contains(word, true) }
        }
    }
    val people = remember(state.profiles, allowedIDs, preferences.blocked, term) {
        state.profiles.filter { (!state.cloudMode || it.id in state.serverProfileIDs) && (allowedIDs == null || it.id in allowedIDs) && it.id !in preferences.blocked &&
            (term.isBlank() || it.handle.contains(term, true) || it.name.contains(term, true)) }
            .sortedWith(compareBy<Profile> { if (it.handle.equals(term, true)) 0 else if (it.handle.startsWith(term, true)) 1 else 2 }.thenBy { it.handle })
    }
    val media = remember(visiblePosts, state.profiles, term, allowedIDs) {
        if (allowedIDs != null) emptyList() else visiblePosts.filter { term.isBlank() || it.caption.contains(term, true) || it.options.tags.contains(term, true) ||
            state.profiles.find { person -> person.id == it.authorID }?.handle?.contains(term, true) == true }
            .sortedByDescending(Post::createdAt)
    }
    val tags = remember(visiblePosts) { visiblePosts.flatMap { it.options.tags.split(Regex("[\\s,]+")) }.map { it.trim().removePrefix("#") }.filter(String::isNotBlank).distinct().take(8) }
    fun saveSearch(value: String) {
        val text = value.trim().take(120)
        if (text.isNotBlank()) vm.act { changeStudio { it.copy(searches = (listOf(text) + it.searches).distinct().take(30)) } }
    }
    fun leaveKeyboard() { keyboard?.hide(); focus.clearFocus() }
    fun choosePerson(id: String) { saveSearch(typed); leaveKeyboard(); profile(id) }
    fun choosePost(value: Post) { saveSearch(typed); leaveKeyboard(); post(value) }
    FloatingPage(title, { leaveKeyboard(); back() }) { padding ->
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = padding, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item(key = "search-intro") {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(if (allowedIDs == null) L("Знайди свій кадр") else L("Знайди автора"), style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
                    Text(if (allowedIDs == null) L("Люди, фото, відео та #теги") else L("Пошук за імʼям або @нікнеймом"), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                }
            }
            item(key = "search-input") {
                SearchBarDefaults.InputField(state = input, onSearch = { query = it; saveSearch(it); leaveKeyboard() }, expanded = true, onExpandedChange = {}, modifier = Modifier.fillMaxWidth(),
                    placeholder = { Text(if (allowedIDs == null) L("Що шукаємо?") else L("Імʼя або @нікнейм")) }, leadingIcon = { Icon(Icons.Outlined.Search, null) },
                    trailingIcon = { if (typed.isNotEmpty()) IconButton(onClick = { input.setTextAndPlaceCursorAtEnd(""); query = "" }, shapes = IconButtonDefaults.shapes()) { Icon(Icons.Outlined.Close, L("Очистити пошук")) } })
            }
            if (allowedIDs == null) item(key = "search-filters") { Choices(listOf(L("Усе"), L("Люди"), L("Публікації")), category, { category = it }, Modifier.fillMaxWidth()) }
            if (typed.isBlank() && state.studio.searches.isNotEmpty()) {
                item(key = "recent-title") {
                    SearchSectionTitle(L("Недавні запити"), L("Очистити")) { vm.act { changeStudio { it.copy(searches = emptyList()) } } }
                }
                val recent = state.studio.searches.take(4)
                item(key = "recent-queries") {
                    Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                        recent.forEachIndexed { index, value ->
                            IslandListItem(index = index, count = recent.size, headlineContent = { Text(value, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                                leadingContent = { Icon(Icons.Outlined.History, null) }, onClick = { input.setTextAndPlaceCursorAtEnd(value); query = value },
                                trailingContent = { IconButton(onClick = { vm.act { changeStudio { it.copy(searches = it.searches - value) } } }, shapes = IconButtonDefaults.shapes()) { Icon(Icons.Outlined.Close, L("Прибрати запит")) } })
                        }
                    }
                }
            }
            if (typed.isBlank() && allowedIDs == null && tags.isNotEmpty()) item(key = "search-tags") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(L("Теми у кадрах"), style = MaterialTheme.typography.titleMedium)
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        tags.forEach { tag -> AssistChip(onClick = { input.setTextAndPlaceCursorAtEnd("#$tag"); query = "#$tag" }, label = { Text("#$tag") }, leadingIcon = { Icon(Icons.Outlined.Tag, null, Modifier.size(18.dp)) }) }
                    }
                }
            }
            if (allowedIDs != null || category != 2) {
                item(key = "people-heading") { SearchSectionTitle(L("Автори · %1\$@", people.size), if (category == 0 && people.size > 4 && allowedIDs == null) L("Усі") else null) { category = 1 } }
                val shown = if (term.isBlank() && category == 0 && allowedIDs == null) people.take(4) else people
                if (shown.isEmpty()) item(key = "no-people") { SearchEmpty(if (term.isBlank()) L("Тут поки немає авторів") else L("Авторів не знайдено"), if (term.isBlank()) L("Профілі зʼявляться тут після їх створення.") else L("Спробуй інше імʼя або @нікнейм.")) }
                else item(key = "people-results") {
                    Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                        shown.forEachIndexed { index, person ->
                            IslandListItem(index = index, count = shown.size, onClick = { choosePerson(person.id) }, headlineContent = { Text(person.name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                                supportingContent = { Text("@${person.handle}", maxLines = 1, color = MaterialTheme.colorScheme.onSurfaceVariant) },
                                leadingContent = { SearchAvatar(person) }, trailingContent = { Icon(Icons.AutoMirrored.Outlined.ArrowForward, null) })
                        }
                    }
                }
            }
            if (allowedIDs == null && category != 1) {
                item(key = "media-heading") { SearchSectionTitle(L("Публікації · %1\$@", media.size)) }
                if (media.isEmpty()) item(key = "no-media") { SearchEmpty(L("Кадрів не знайдено"), L("Спробуй інший опис або #тег.")) }
                itemsIndexed(media.chunked(2), key = { _, row -> "media-${row.first().id}" }) { _, row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        row.forEach { value ->
                            Card(onClick = { choosePost(value) }, modifier = Modifier.weight(1f), shape = MaterialTheme.shapes.large, colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)) {
                                Box(Modifier.fillMaxWidth().aspectRatio(.82f)) {
                                    MediaPoster(value.items[value.options.coverIndex.coerceIn(0, value.items.lastIndex)], vm.repository, Modifier.fillMaxSize(), atSeconds = value.extras.coverTime)
                                    Surface(Modifier.align(Alignment.TopEnd).padding(8.dp), shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                                        Icon(if (value.photo) Icons.Outlined.PhotoLibrary else Icons.Outlined.PlayArrow, if (value.photo) L("Фото") else L("Відео"), Modifier.padding(6.dp).size(18.dp))
                                    }
                                }
                                Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(value.caption.ifBlank { if (value.photo) L("Фотоісторія") else L("Відеокадр") }, maxLines = 2, minLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelLarge)
                                    Text(value.authorID?.let { id -> state.profiles.find { it.id == id }?.let { "@${it.handle}" } } ?: L("Кадр"), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable private fun SearchSectionTitle(title: String, action: String? = null, onAction: () -> Unit = {}) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
        if (action != null) TextButton(onClick = onAction, shapes = ButtonDefaults.shapes()) { Text(action) }
    }
}

@Composable private fun SearchAvatar(profile: Profile) {
    val data = remember(profile.avatar) { profile.avatar?.let { runCatching { Base64.decode(it, Base64.DEFAULT) }.getOrNull() } }
    Box(Modifier.size(44.dp).clip(CircleShape).background(MaterialTheme.colorScheme.secondaryContainer), contentAlignment = Alignment.Center) {
        if (data != null) AsyncImage(data, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else Icon(Icons.Outlined.Person, null, Modifier.size(26.dp), tint = MaterialTheme.colorScheme.onSecondaryContainer)
    }
}

@Composable private fun SearchEmpty(title: String, hint: String) {
    Column(Modifier.fillMaxWidth().padding(vertical = 20.dp), verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Icon(Icons.Outlined.SearchOff, null, Modifier.size(32.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(title, style = MaterialTheme.typography.titleSmall)
        Text(hint, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
    }
}
