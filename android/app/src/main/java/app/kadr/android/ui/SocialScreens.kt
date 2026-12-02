@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
package app.kadr.android.ui

import app.kadr.android.L


import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*

@Composable fun CommentsSheet(vm: KadrViewModel, state: AppState, post: Post, close: () -> Unit, account: () -> Unit) {
    var input by rememberSaveable(post.id) { mutableStateOf("") }
    var reply by remember { mutableStateOf<Comment?>(null) }
    var selected by remember { mutableStateOf<Comment?>(null) }
    var editing by remember { mutableStateOf<Comment?>(null) }
    var editText by remember { mutableStateOf("") }
    var popular by rememberSaveable { mutableStateOf(false) }
    val comments = state.comments[post.id].orEmpty().filter { comment -> state.studio.preferences.mutedWords.none { it.isNotBlank() && comment.text.contains(it, true) } }.sortedWith(compareByDescending<Comment> { it.pinned }.thenByDescending { if (popular) it.likes.size.toDouble() else it.createdAt })
    ModalBottomSheet(onDismissRequest = close) {
        Column(Modifier.fillMaxWidth().imePadding().navigationBarsPadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) { Text(L("Коментарі · %1\$@", comments.size), style = MaterialTheme.typography.titleLarge); Spacer(Modifier.weight(1f)); TextButton(onClick = { popular = !popular }, shapes = ButtonDefaults.shapes()) { Text(if (popular) L("Популярні") else L("Нові")) } }
            LazyColumn(Modifier.fillMaxWidth().heightIn(min = 120.dp, max = 390.dp), contentPadding = PaddingValues(16.dp)) {
                if (comments.isEmpty()) item { EmptyMessage(L("Почни розмову"), L("Перший коментар може надихнути автора.")) }
                items(comments, key = { it.id }) { comment ->
                    Column(Modifier.fillMaxWidth().combinedClickable(onClick = { reply = comment }, onLongClick = { selected = comment }).padding(vertical = 10.dp)) {
                        val author = state.profiles.find { it.id.equals(comment.authorID, true) }
                        Text((author?.let { "@" + it.handle } ?: L("Користувач")) + if (post.authorID == comment.authorID) L(" · автор") else "", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
                        if (comment.pinned) Text(L("Закріплено автором"), style = MaterialTheme.typography.labelSmall)
                        comment.parentID?.let { parent -> comments.find { it.id == parent }?.let { Text("↳ ${it.text.take(70)}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) } }
                        Text(comment.text)
                        Row(verticalAlignment = Alignment.CenterVertically) { TextButton(onClick = { reply = comment }, shapes = ButtonDefaults.shapes()) { Text(L("Відповісти")) }; Spacer(Modifier.weight(1f)); IconButton(onClick = { if (state.active == null) account() else vm.act { updateComment(post, comment) } }, shapes = IconButtonDefaults.shapes()) { Icon(if (state.activeID in comment.likes) Icons.Outlined.Favorite else Icons.Outlined.FavoriteBorder, L("Лайк коментаря")) }; Text("${comment.likes.size}") }
                    }
                }
            }
            reply?.let { Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) { Text(L("Відповідь: %1\$@", it.text.take(55)), Modifier.weight(1f), style = MaterialTheme.typography.bodySmall); IconButton(onClick = { reply = null }, shapes = IconButtonDefaults.shapes()) { Icon(Icons.Outlined.Close, L("Скасувати відповідь")) } } }
            if (state.active == null) Button(onClick = account, modifier = Modifier.fillMaxWidth().padding(16.dp), shapes = ButtonDefaults.shapes(), border = islandRim()) { Text(L("Увійти, щоб коментувати")) }
            else if (post.options.allowsComments) Row(Modifier.padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                OutlinedTextField(input, { input = it }, modifier = Modifier.weight(1f), placeholder = { Text(L("Написати коментар…")) }, shape = MaterialTheme.shapes.extraLarge, maxLines = 3)
                IconButton(onClick = { vm.act { addComment(post, input, reply?.id); input = ""; reply = null } }, enabled = input.isNotBlank(), shapes = IconButtonDefaults.shapes()) { Icon(Icons.AutoMirrored.Outlined.Send, L("Надіслати")) }
            } else Text(L("Автор вимкнув коментарі"), Modifier.padding(24.dp))
        }
    }
    selected?.let { comment -> AlertDialog(onDismissRequest = { selected = null }, title = { Text(L("Коментар")) }, text = { Column {
        TextButton(onClick = { reply = comment; selected = null }, shapes = ButtonDefaults.shapes()) { Text(L("Відповісти")) }
        if (comment.authorID == state.activeID) {
            TextButton(onClick = { editing = comment; editText = comment.text; selected = null }, shapes = ButtonDefaults.shapes()) { Text(L("Редагувати")) }
            TextButton(onClick = { vm.act { updateComment(post, comment, delete = true) }; selected = null }, shapes = ButtonDefaults.shapes()) { Text(L("Видалити")) }
        }
        if (post.authorID == state.activeID) TextButton(onClick = { vm.act { updateComment(post, comment, pin = true) }; selected = null }, shapes = ButtonDefaults.shapes()) { Text(if (comment.pinned) L("Відкріпити") else L("Закріпити")) }
    } }, confirmButton = { TextButton(onClick = { selected = null }, shapes = ButtonDefaults.shapes()) { Text(L("Закрити")) } }) }
    editing?.let { comment -> AlertDialog(onDismissRequest = { editing = null }, title = { Text(L("Редагувати коментар")) }, text = { OutlinedTextField(editText, { editText = it }) }, confirmButton = { TextButton(onClick = { vm.act { updateComment(post, comment, text = editText); editing = null } }, enabled = editText.isNotBlank(), shapes = ButtonDefaults.shapes()) { Text(L("Зберегти")) } }, dismissButton = { TextButton(onClick = { editing = null }, shapes = ButtonDefaults.shapes()) { Text(L("Скасувати")) } }) }
}
