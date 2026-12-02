package app.kadr.android.data

import android.content.Context
import android.net.*
import java.util.concurrent.atomic.AtomicReference

class ConnectionWatcher(context:Context,onReconnect:()->Unit) {
    private val manager=context.getSystemService(ConnectivityManager::class.java)
    private val current=AtomicReference<Network?>(null)
    private val callback=object:ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network:Network,capabilities:NetworkCapabilities) {
            if(capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) {
                if(current.getAndSet(network)!=network)onReconnect()
            }else current.compareAndSet(network,null)
        }
        override fun onLost(network:Network){current.compareAndSet(network,null)}
    }
    init{manager.registerDefaultNetworkCallback(callback)}
    fun close(){runCatching{manager.unregisterNetworkCallback(callback)}}
}
