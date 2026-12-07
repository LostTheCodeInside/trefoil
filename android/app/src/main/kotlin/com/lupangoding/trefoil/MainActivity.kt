package com.lupangoding.trefoil

import android.content.Intent
import android.os.Bundle
import com.lupangoding.trefoil.bridge.IncomingLinks
import com.lupangoding.trefoil.bridge.TrefoilBridge
import com.lupangoding.trefoil.bridge.UpdateBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    private var bridge: TrefoilBridge? = null
    private var updates: UpdateBridge? = null
    private var incoming: IncomingLinks? = null

    /** Whether this activity is being recreated rather than started. */
    private var restored = false

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before super: configureFlutterEngine runs inside it.
        restored = savedInstanceState != null
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        bridge = TrefoilBridge(this, flutterEngine.dartExecutor.binaryMessenger).also { it.attach() }
        updates = UpdateBridge(this, flutterEngine.dartExecutor.binaryMessenger).also { it.attach() }
        incoming = IncomingLinks(flutterEngine.dartExecutor.binaryMessenger).also { it.attach() }
        // A recreated activity, or one reopened from Recents, still carries the intent
        // it was first started with. That link was offered then; offering it again
        // would bring the sheet back every time the app is opened.
        val fromRecents = (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0
        if (!restored && !fromRecents) incoming?.offer(intent)
    }

    override fun onStart() {
        super.onStart()
        bridge?.onStart()
    }

    override fun onStop() {
        bridge?.onStop()
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        incoming?.offer(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // The VPN consent dialog and the backup file pickers report back here;
        // anything else belongs to plugins.
        if (bridge?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        bridge?.detach()
        bridge = null
        updates?.detach()
        updates = null
        incoming?.detach()
        incoming = null
        super.onDestroy()
    }
}
