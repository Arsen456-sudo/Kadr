@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.kadr.android.ui

import app.kadr.android.L


import android.Manifest
import android.content.pm.PackageManager
import android.media.MediaRecorder
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import kotlinx.coroutines.delay
import java.io.File

@Composable fun VoiceMessageSheet(close:()->Unit,send:(android.net.Uri)->Unit) {
    val context=LocalContext.current
    val file=remember{File(context.cacheDir,"voice-${java.util.UUID.randomUUID()}.m4a")}
    var recorder by remember{mutableStateOf<MediaRecorder?>(null)}
    var recording by remember{mutableStateOf(false)}
    var ready by remember{mutableStateOf(false)}
    var seconds by remember{mutableIntStateOf(0)}
    var sent by remember{mutableStateOf(false)}
    var problem by remember{mutableStateOf<String?>(null)}
    fun stop(){runCatching{recorder?.stop()};recorder?.release();recorder=null;recording=false;ready=file.exists()&&file.length()>0}
    fun start(){try {
        val next=if(android.os.Build.VERSION.SDK_INT>=31)MediaRecorder(context)else @Suppress("DEPRECATION") MediaRecorder()
        recorder=next
        next.setAudioSource(MediaRecorder.AudioSource.MIC);next.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4);next.setAudioEncoder(MediaRecorder.AudioEncoder.AAC);next.setAudioSamplingRate(44100);next.setAudioEncodingBitRate(192000);next.setOutputFile(file.absolutePath);next.prepare();next.start();recorder=next;recording=true;ready=false;seconds=0
    }catch(failure:Exception){problem=failure.localizedMessage;recorder?.release();recorder=null}}
    val permission=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()){granted->if(granted)start()else problem=L("Дозволь доступ до мікрофона в налаштуваннях Android.")}
    LaunchedEffect(recording){while(recording){delay(1000);seconds++;if(seconds>=180)stop()}}
    DisposableEffect(Unit){onDispose{runCatching{recorder?.stop()};recorder?.release();if(!sent)file.delete()}}
    ModalBottomSheet(onDismissRequest=close){Column(Modifier.fillMaxWidth().padding(24.dp).navigationBarsPadding(),horizontalAlignment=Alignment.CenterHorizontally,verticalArrangement=Arrangement.spacedBy(20.dp)) {
        Text(L("Голосове повідомлення"),style=MaterialTheme.typography.headlineSmall)
        Text(android.text.format.DateUtils.formatElapsedTime(seconds.toLong()),style=MaterialTheme.typography.displayMedium)
        problem?.let{Text(it,color=MaterialTheme.colorScheme.error)}
        FilledTonalIconButton(onClick={if(recording)stop()else if(ContextCompat.checkSelfPermission(context,Manifest.permission.RECORD_AUDIO)==PackageManager.PERMISSION_GRANTED)start()else permission.launch(Manifest.permission.RECORD_AUDIO)},modifier=Modifier.size(76.dp),shapes=IconButtonDefaults.shapes()){Icon(if(recording)Icons.Outlined.Stop else Icons.Outlined.Mic,if(recording)L("Зупинити запис") else L("Почати запис"),Modifier.size(32.dp))}
        Button(onClick={sent=true;send(android.net.Uri.fromFile(file))},enabled=ready&&!recording,shapes=ButtonDefaults.shapes(),modifier=Modifier.fillMaxWidth()){Text(L("Надіслати"))}
    }}
}
