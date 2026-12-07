package com.lupangoding.trefoil.bridge

import android.content.Context
import com.lupangoding.trefoil.core.CoreCalls
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandClientHandler
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LogIterator
import io.nekohasekai.libbox.OutboundGroupItemIterator
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.StringIterator

/**
 * Reads live status and logs out of the running core.
 *
 * The core does not push into the UI directly. It hosts a command server on a socket
 * of its own, and this client subscribes to it — the same path sing-box's own clients
 * use. Going through the documented channel rather than touching the service object
 * means the core can later move to its own process without the UI noticing.
 *
 * Callbacks run through [deliver]: on the core's own Go thread unless the caller
 * passes something else, such as the main thread's Handler.
 */
class CoreClient(
    private val context: Context,
    private val onStatus: (StatusMessage) -> Unit,
    private val onLogs: (List<Pair<Int, String>>) -> Unit,
    private val onGroups: (List<Map<String, Any?>>) -> Unit,
    private val onClashMode: (String) -> Unit,
    private val onConnectedChange: (Boolean) -> Unit,
    /**
     * Whether to subscribe to logs and the quick mode as well. Only the screen shows
     * them; a client that never reads them would only make the core send them.
     */
    private val uiStreams: Boolean = true,
    /**
     * Where the callbacks run. Whether their connection is still the current one is
     * checked there, right before each runs, so a report that was already on its way
     * when [stop] was called cannot land after the "disconnected" that follows it.
     */
    private val deliver: (Runnable) -> Unit = { it.run() },
) {

    @Volatile
    private var client: CommandClient? = null

    /** Receives the callbacks of [client], and only of it. */
    @Volatile
    private var session: Session? = null
    private val lane = CoreCalls.Lane()

    /**
     * [intervalSeconds] is how often the core reports; see AppPrefs.
     *
     * Returns at once, as [stop] does: connecting waits for the core to answer, and
     * the callers are the main thread and the core's own callbacks.
     */
    fun start(intervalSeconds: Int = 1) = lane.post { open(intervalSeconds) }

    fun stop() = lane.post { close() }

    private fun open(intervalSeconds: Int) {
        if (client != null) return
        val options = CommandClientOptions().apply {
            // Nanoseconds — this is a Go time.Duration.
            statusInterval = intervalSeconds.coerceAtLeast(1) * 1_000_000_000L
            addCommand(Libbox.CommandStatus)
            // Outbound groups carry the latency measurements and the current
            // selection, which is what lets the UI show and change them live.
            addCommand(Libbox.CommandGroup)
            if (uiStreams) {
                addCommand(Libbox.CommandLog)
                // Carries the quick mode (Rule/Global/Direct) and its changes.
                addCommand(Libbox.CommandClashMode)
            }
        }
        val s = Session()
        val c = CommandClient(s, options)
        session = s
        client = c
        // connect() fails whenever the tunnel is down, which is an ordinary state
        // rather than an error: the UI simply shows nothing until the core is up.
        runCatching { c.connect() }.onFailure { close() }
    }

    private fun close() {
        val c = client ?: return
        client = null
        session?.live = false
        session = null
        runCatching { c.disconnect() }
        // Said here, once, rather than left to the closed client: each of its streams
        // reports its own end a moment later, which can land after the next client's
        // first reports and wipe them.
        deliver(Runnable { onConnectedChange(false) })
    }

    private fun connectedClient(): CommandClient = client ?: error("The tunnel is not running")

    /** Measures every member of a group. Results arrive through [Session.writeGroups]. */
    suspend fun urlTest(groupTag: String) = CoreCalls.call { connectedClient().urlTest(groupTag) }

    /** Switches the active server without restarting the tunnel. */
    suspend fun selectOutbound(groupTag: String, outboundTag: String) =
        CoreCalls.call { connectedClient().selectOutbound(groupTag, outboundTag) }

    /**
     * Switches the quick routing mode.
     *
     * No reconnect: the rules for every mode are already in the running config, and
     * only which of them matches changes.
     */
    suspend fun setClashMode(mode: String) = CoreCalls.call { connectedClient().setClashMode(mode) }

    /**
     * The callbacks of one connection. Once that connection is closed they are
     * dropped, so a client that has been replaced cannot speak over its successor.
     */
    private inner class Session : CommandClientHandler {

        @Volatile
        var live = true

        /** Runs [block] through [deliver], unless this connection has been closed by then. */
        private fun send(block: () -> Unit) {
            if (live) deliver(Runnable { if (live) block() })
        }

        override fun connected() = send { onConnectedChange(true) }

        override fun disconnected(message: String?) = send { onConnectedChange(false) }

        override fun writeStatus(message: StatusMessage) = send { onStatus(message) }

        override fun writeLogs(messages: LogIterator) {
            if (!live) return
            val batch = mutableListOf<Pair<Int, String>>()
            while (messages.hasNext()) {
                val entry = messages.next()
                batch.add(entry.level to entry.message)
            }
            if (batch.isNotEmpty()) send { onLogs(batch) }
        }

        override fun clearLogs() = send { onLogs(emptyList()) }

        override fun writeGroups(groups: OutboundGroupIterator?) {
            if (!live) return
            val out = mutableListOf<Map<String, Any?>>()
            while (groups != null && groups.hasNext()) {
                val group = groups.next()
                val items = mutableListOf<Map<String, Any?>>()
                val iterator = group.items
                while (iterator.hasNext()) {
                    val item = iterator.next()
                    items.add(
                        mapOf(
                            "tag" to item.tag,
                            "type" to item.type,
                            // 0 means "never measured"; anything else is milliseconds.
                            "delay" to item.getURLTestDelay(),
                            "testedAt" to item.getURLTestTime(),
                        ),
                    )
                }
                out.add(
                    mapOf(
                        "tag" to group.tag,
                        "type" to group.type,
                        "selected" to group.selected,
                        "selectable" to group.selectable,
                        "items" to items,
                    ),
                )
            }
            send { onGroups(out) }
        }

        override fun initializeClashMode(modes: StringIterator?, currentMode: String?) =
            send { onClashMode(currentMode.orEmpty()) }

        override fun updateClashMode(newMode: String?) = send { onClashMode(newMode.orEmpty()) }

        /** Groups arrive through writeGroups; this per-item stream is not used. */
        override fun writeOutbounds(message: OutboundGroupItemIterator?) = Unit

        override fun setDefaultLogLevel(level: Int) = Unit
        override fun writeConnectionEvents(events: ConnectionEvents?) = Unit
    }
}
