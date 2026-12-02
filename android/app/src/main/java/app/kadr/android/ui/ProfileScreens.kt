@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color as AndroidColor
import android.net.Uri
import android.util.Base64
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*
import coil3.compose.AsyncImage
import com.google.zxing.BarcodeFormat
import com.google.zxing.MultiFormatWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

@Composable fun AccountDialog(vm: KadrViewModel, state: AppState, onClose: () -> Unit, edit: Boolean = false) {
    if(!edit && state.cloudMode){CloudAccountScreen(vm,onClose);return}
    if(edit){ProfileIdentityEditor(vm,state,onClose);return}
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = LocalFocusManager.current
    var name by rememberSaveable { mutableStateOf(if (edit) state.active?.name.orEmpty() else "") }
    var handle by rememberSaveable { mutableStateOf(if (edit) state.active?.handle.orEmpty() else "") }
    var bio by rememberSaveable { mutableStateOf(if (edit) state.active?.bio.orEmpty() else "") }
    var photo by remember { mutableStateOf<Uri?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { photo = it }
    val problem = AccountRules.validate(handle, name, state.profiles, if (edit) state.activeID else null)
    AlertDialog(onDismissRequest = onClose, title = { Text(if (edit) L("Редагувати профіль") else L("Твій профіль у Кадрі")) }, text = {
        Column(Modifier.heightIn(max = 440.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (!edit) Text(L("Локальний акаунт на цьому пристрої. Вхід Google / Apple буде доступний після підключення сервера."), style = MaterialTheme.typography.bodySmall)
            OutlinedTextField(name, { name = it }, label = { Text(L("Імʼя")) }, singleLine = true)
            OutlinedTextField(handle, { handle = it }, label = { Text(L("Унікальний @нікнейм")) }, prefix = { Text("@") }, singleLine = true)
            OutlinedTextField(bio, { bio = it }, label = { Text(L("Про себе")) })
            if (name.isNotEmpty() && handle.isNotEmpty() && problem != null) Text(problem, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            OutlinedButton(onClick = { picker.launch("image/*") }, shapes = ButtonDefaults.shapes(), border = islandRim()) { Icon(Icons.Outlined.AddPhotoAlternate, null); Text(if (photo == null) L("Фото профілю") else L("Фото вибрано")) }
            if (!edit && state.profiles.isNotEmpty()) {
                Text(L("Увійти в локальний акаунт"), style = MaterialTheme.typography.labelLarge)
                state.profiles.forEach { profile -> TextButton(onClick = { vm.act { activate(profile.id); onClose() } }, shapes = ButtonDefaults.shapes()) { Text("@" + profile.handle) } }
            }
        }
    }, confirmButton = { Button(onClick = { focus.clearFocus(); keyboard?.hide(); vm.act { if (edit) editProfile(name, handle, bio) else createAccount(handle, name, bio = bio); photo?.let { setPhoto(it) }; onClose() } }, enabled = problem == null, shapes = ButtonDefaults.shapes(), border = islandRim()) { Text(if (edit) L("Зберегти") else L("Створити")) } }, dismissButton = { TextButton(onClick = onClose, shapes = ButtonDefaults.shapes()) { Text(L("Скасувати")) } })
}

private val profilePaletteCache = android.util.LruCache<String, Color>(16)

@Composable internal fun ProfilePalette(file: File?, fallback: Color, revision: Int = 0, avatar: String? = null): Color {
    val source=file?.takeIf{it.exists()}
    val key=source?.let{"${it.path}:${it.length()}:${it.lastModified()}"} ?: avatar?.hashCode()?.toString() ?: return fallback
    val palette by produceState(profilePaletteCache[key] ?: fallback,key,revision) {
        profilePaletteCache[key]?.let{value=it;return@produceState}
        value=withContext(Dispatchers.IO) {
            runCatching {
                val bytes=if(source==null)avatar?.let{Base64.decode(it,Base64.DEFAULT)}else null
                val bitmap=ProfileBitmap.decode(source,bytes,320) ?: return@runCatching fallback
                var r=0L;var g=0L;var b=0L;var count=0
                for(y in (bitmap.height*.92f).toInt().coerceAtLeast(0) until (bitmap.height*.985f).toInt().coerceAtLeast(1)) {
                    for(x in 0 until bitmap.width step 2){val color=bitmap.getPixel(x,y.coerceAtMost(bitmap.height-1));r+=AndroidColor.red(color);g+=AndroidColor.green(color);b+=AndroidColor.blue(color);count++}
                }
                bitmap.recycle()
                if(count==0)fallback else Color((r/count).toInt(),(g/count).toInt(),(b/count).toInt()).also{profilePaletteCache.put(key,it)}
            }.getOrDefault(fallback)
        }
    }
    return palette
}

@Composable fun AuthorAvatarButton(profile: Profile?, onClick: () -> Unit) {
    val bytes = remember(profile?.avatar) { profile?.avatar?.let { runCatching { Base64.decode(it, Base64.DEFAULT) }.getOrNull() } }
    OutlinedIconButton(onClick = onClick, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(48.dp), border = islandRim(), colors = IconButtonDefaults.outlinedIconButtonColors(containerColor = MaterialTheme.colorScheme.surfaceContainerHigh, contentColor = MaterialTheme.colorScheme.onSurface)) {
        if (bytes == null) Icon(Icons.Outlined.AccountCircle, L("Автор"))
        else AsyncImage(bytes, L("Відкрити профіль автора"), Modifier.size(34.dp).clip(androidx.compose.foundation.shape.CircleShape), contentScale = ContentScale.Crop)
    }
}
