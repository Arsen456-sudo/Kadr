package app.kadr.android.ui

import android.content.ClipData
import android.content.ClipboardManager
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import app.kadr.android.L
import app.kadr.android.data.AppFailure

@Composable fun FailureDialog(failure:AppFailure,dismiss:()->Unit) {
    val context=LocalContext.current
    val info=context.packageManager.getPackageInfo(context.packageName,0)
    val build=if(android.os.Build.VERSION.SDK_INT>=28)info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
    val report=failure.report("${info.versionName} ($build)")+"\nOS: ${android.os.Build.VERSION.RELEASE}\nABI: ${android.os.Build.SUPPORTED_ABIS.firstOrNull().orEmpty()}"
    AlertDialog(onDismissRequest=dismiss,title={Text("Kadr Error")},text={SelectionContainer{Text(report,fontFamily=FontFamily.Monospace,style=MaterialTheme.typography.bodySmall)}},
        confirmButton={TextButton(onClick=dismiss){Text(L("Гаразд"))}},dismissButton={TextButton(onClick={context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Kadr diagnostic",report))}){Text(L("Copy"))}})
}
