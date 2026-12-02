@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.kadr.android.KadrViewModel
import app.kadr.android.data.*

@Composable fun ProfileIdentityEditor(vm:KadrViewModel,state:AppState,close:()->Unit) {
    val person=state.active ?: return
    val name=rememberTextFieldState(person.name);val handle=rememberTextFieldState(person.handle);val bio=rememberTextFieldState(person.bio)
    val busy by vm.authBusy.collectAsStateWithLifecycle();val error by vm.authError.collectAsStateWithLifecycle()
    Dialog(onDismissRequest=close,properties=DialogProperties(usePlatformDefaultWidth=false,decorFitsSystemWindows=false)){
        FloatingPage(L("Редагувати профіль"),close){padding->LazyColumn(contentPadding=padding,verticalArrangement=Arrangement.spacedBy(16.dp)){
            item{OutlinedTextField(state=name,label={Text(L("Імʼя"))},modifier=Modifier.fillMaxWidth(),lineLimits=TextFieldLineLimits.SingleLine,shape=MaterialTheme.shapes.large)}
            item{OutlinedTextField(state=handle,label={Text(L("Імʼя користувача"))},prefix={Text("@")},modifier=Modifier.fillMaxWidth(),lineLimits=TextFieldLineLimits.SingleLine,shape=MaterialTheme.shapes.large)}
            item{OutlinedTextField(state=bio,label={Text(L("Опис профілю"))},modifier=Modifier.fillMaxWidth(),lineLimits=TextFieldLineLimits.MultiLine(minHeightInLines=3),shape=MaterialTheme.shapes.large)}
            error?.let{item{Text(it,color=MaterialTheme.colorScheme.error)}}
            item{Button(onClick={vm.updateProfile(name.text.toString(),handle.text.toString(),bio.text.toString(),close)},enabled=!busy&&AccountRules.validate(handle.text.toString(),name.text.toString(),state.profiles,person.id)==null,modifier=Modifier.fillMaxWidth(),shapes=ButtonDefaults.shapes()){if(busy)CircularProgressIndicator(Modifier.size(20.dp),strokeWidth=2.dp)else Text(L("Зберегти"))}}
        }}
    }
}
