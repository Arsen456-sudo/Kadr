@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.maxLength
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.kadr.android.KadrViewModel
import app.kadr.android.data.AccountRules
import coil3.compose.AsyncImage

@Composable fun CloudAccountScreen(vm:KadrViewModel,close:()->Unit) {
    val step by vm.authStep.collectAsStateWithLifecycle()
    val busy by vm.authBusy.collectAsStateWithLifecycle()
    val problem by vm.authError.collectAsStateWithLifecycle()
    val emailField = rememberTextFieldState()
    val email = emailField.text.toString()
    val codeField = rememberTextFieldState()
    val code = codeField.text.toString()
    val nameField = rememberTextFieldState()
    val name = nameField.text.toString()
    val handleField = rememberTextFieldState()
    val handle = handleField.text.toString()
    val bioField = rememberTextFieldState()
    val bio = bioField.text.toString()
    var photo by remember{mutableStateOf<Uri?>(null)}
    val picker=rememberLauncherForActivityResult(ActivityResultContracts.GetContent()){photo=it}
    LaunchedEffect(step){if(step=="done")close()}
    Dialog(onDismissRequest={if(!busy)close()},properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=false)) {
        FloatingPage(if(step=="profile")L("Створи профіль") else L("Увійти або створити акаунт"),{if(!busy)close()}) { padding ->
            LazyColumn(Modifier.fillMaxSize().imePadding(),contentPadding=padding,verticalArrangement=Arrangement.spacedBy(20.dp)) {
                item { Spacer(Modifier.height(20.dp));Icon(Icons.Outlined.PlayCircle,null,Modifier.size(64.dp),tint=MaterialTheme.colorScheme.primary) }
                item { Text(when(step){"code"->L("Перевір пошту");"profile"->L("Твоя історія починається тут");else->L("Твій Кадр")},style=MaterialTheme.typography.headlineLarge,fontWeight=FontWeight.Bold) }
                if(step=="profile") {
                    item { Box(Modifier.fillMaxWidth(),contentAlignment=Alignment.Center) {
                        FilledTonalIconButton(onClick={picker.launch("image/*")},modifier=Modifier.size(112.dp),shapes=IconButtonDefaults.shapes()) {
                            if(photo!=null)AsyncImage(photo,null,Modifier.fillMaxSize().clip(CircleShape),contentScale=ContentScale.Crop)
                            else Icon(Icons.Outlined.Person,L("Фото профілю"),Modifier.size(64.dp))
                        }
                    } }
                    item { Text(L("Торкнись силуету, щоб додати фото"),style=MaterialTheme.typography.bodyMedium,color=MaterialTheme.colorScheme.onSurfaceVariant) }
                    item { OutlinedTextField(state=nameField,modifier=Modifier.fillMaxWidth(),label={Text(L("Імʼя"))},lineLimits=TextFieldLineLimits.SingleLine,shape=MaterialTheme.shapes.large) }
                    item { OutlinedTextField(state=handleField,modifier=Modifier.fillMaxWidth(),label={Text(L("Імʼя користувача"))},prefix={Text("@")},lineLimits=TextFieldLineLimits.SingleLine,shape=MaterialTheme.shapes.large,supportingText={Text(L("Унікальний @нікнейм: 3–30 латинських літер, цифри, крапка або _."))}) }
                    item { OutlinedTextField(state=bioField,modifier=Modifier.fillMaxWidth(),label={Text(L("Опис профілю"))},shape=MaterialTheme.shapes.large,lineLimits=TextFieldLineLimits.MultiLine(minHeightInLines=2)) }
                } else if(step=="code") {
                    item { Text(email,style=MaterialTheme.typography.titleMedium) }
                    item { OutlinedTextField(state=codeField,modifier=Modifier.fillMaxWidth(),label={Text(L("Код або посилання з листа"))},lineLimits=TextFieldLineLimits.SingleLine,shape=MaterialTheme.shapes.large,keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Ascii)) }
                    item { TextButton(onClick={vm.requestCode(email)},enabled=!busy,shapes=ButtonDefaults.shapes()){Text(L("Отримати лист для входу"))} }
                } else {
                    item { Text(L("Увійди, щоб публікувати кадри, зберігати улюблене й спілкуватися. Без акаунта можна переглядати відкриті публікації."),style=MaterialTheme.typography.bodyLarge) }
                    item { OutlinedTextField(state=emailField,modifier=Modifier.fillMaxWidth(),label={Text(L("Електронна пошта"))},lineLimits=TextFieldLineLimits.SingleLine,shape=MaterialTheme.shapes.large,keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Email)) }
                }
                problem?.let { error ->item { Text(error,color=MaterialTheme.colorScheme.error) } }
                item {
                    val enabled=!busy && when(step){"code"->code.isNotBlank();"profile"->name.isNotBlank()&&Regex("[a-z0-9._]{3,30}").matches(AccountRules.normalize(handle));else->email.contains('@')&&email.substringAfter('@').contains('.')}
                    Button(onClick={when(step){"code"->vm.verifyCode(email,code);"profile"->vm.createCloudProfile(handle,name,bio,photo);else->vm.requestCode(email)}},modifier=Modifier.fillMaxWidth().heightIn(min=54.dp),enabled=enabled,shapes=ButtonDefaults.shapes()) {
                        if(busy)CircularProgressIndicator(Modifier.size(22.dp),strokeWidth=2.dp)else Text(if(step=="profile")L("Створити профіль") else L("Продовжити"))
                    }
                }
                if(step=="email")item { TextButton(onClick=close,modifier=Modifier.fillMaxWidth(),shapes=ButtonDefaults.shapes()){Text(L("Дивитися без акаунта"))} }
            }
        }
    }
}
