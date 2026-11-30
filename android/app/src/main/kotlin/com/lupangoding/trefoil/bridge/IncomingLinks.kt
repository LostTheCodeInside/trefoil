package com.lupangoding.trefoil.bridge

import android.content.Intent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Text handed to the app: shared from another app, or a link tapped in a browser or
 * a chat. Held here until Dart takes it, because the one that starts the app arrives
 * before Dart is listening.
 *
 * Nothing is imported on this side. Dart only fills in the add sheet with it, and the
 * user adds it from there: any app can send this, and any web page can open a link.
 */
class IncomingLinks(messenger: BinaryMessenger) {

    private val channel = MethodChannel(messenger, "trefoil/incoming")
    private var pending: String? = null

    fun attach() {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> {
                    result.success(pending)
                    pending = null
                }
                else -> result.notImplemented()
            }
        }
    }

    fun detach() {
        channel.setMethodCallHandler(null)
    }

    /** Keeps what [intent] carries, if anything, and tells Dart it is there. */
    fun offer(intent: Intent?) {
        pending = textOf(intent ?: return) ?: return
        // Dropped if Dart is not listening yet; it asks once it is.
        channel.invokeMethod("arrived", null)
    }

    companion object {
        /** Far more than any list of links someone shares. Longer is not one. */
        const val MAX_CHARS = 256 * 1024

        fun textOf(intent: Intent): String? {
            val raw = when (intent.action) {
                Intent.ACTION_SEND ->
                    if (intent.type?.startsWith("text/") == true) {
                        intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                    } else {
                        null
                    }
                Intent.ACTION_VIEW -> intent.dataString
                else -> null
            }
            return raw?.trim()?.takeIf { it.isNotEmpty() && it.length <= MAX_CHARS }
        }
    }
}
