package app.kadr.android

import android.os.Bundle
import android.content.Intent
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.activity.SystemBarStyle
import androidx.activity.viewModels
import androidx.activity.compose.setContent
import androidx.compose.runtime.*
import app.kadr.android.ui.KadrApp
import app.kadr.android.data.ProfileLinks

class MainActivity:ComponentActivity() {
    private val vm:KadrViewModel by viewModels()
    private var incomingHandle by mutableStateOf<String?>(null)
    private var linkRevision by mutableLongStateOf(0)
    override fun onCreate(savedInstanceState:Bundle?) {
        super.onCreate(savedInstanceState)
        L10n.initialize(applicationContext)
        enableEdgeToEdge(statusBarStyle=SystemBarStyle.dark(android.graphics.Color.TRANSPARENT),navigationBarStyle=SystemBarStyle.dark(android.graphics.Color.TRANSPARENT))
        window.navigationBarColor=android.graphics.Color.TRANSPARENT
        if(android.os.Build.VERSION.SDK_INT>=29)window.isNavigationBarContrastEnforced=false
        incomingHandle=ProfileLinks.handle(intent?.dataString)
        setContent{KadrApp(vm,incomingHandle,linkRevision)}
    }
    override fun onNewIntent(intent:Intent){super.onNewIntent(intent);setIntent(intent);incomingHandle=ProfileLinks.handle(intent.dataString);linkRevision++}
    override fun onStart(){super.onStart();vm.setForeground(true)}
    override fun onStop(){vm.setForeground(false);super.onStop()}
}
