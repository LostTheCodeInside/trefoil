package com.lupangoding.trefoil.core

import android.content.Context
import java.io.File
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import org.json.JSONObject

/**
 * Daily upload and download totals.
 *
 * Recorded here rather than in Dart because the tunnel is expected to run with the
 * app closed — which is most of the time — and a Dart-side recorder would simply miss
 * that traffic.
 *
 * The core reports totals for the current session, so deltas are derived by
 * comparing against the previous reading; a total that went down means the session
 * restarted and the new value is itself the delta.
 */
object UsageHistory {

    /** Long enough to answer "how much this month", short enough to stay small. */
    private const val KEEP_DAYS = 90

    /**
     * Status arrives every second; writing that often would be pointless churn. The
     * counts wait in memory and are also written when the tunnel stops, when the
     * screen goes off, when Android asks for memory back, when the app comes to the
     * front, and when the date changes. A kill gives no warning, so it costs at most
     * this much.
     */
    private const val FLUSH_AFTER_MS = 2 * 60_000L

    private val dayFormat = SimpleDateFormat("yyyy-MM-dd", Locale.US)

    private var lastUplinkTotal = 0L
    private var lastDownlinkTotal = 0L
    private var pendingUp = 0L
    private var pendingDown = 0L
    private var lastFlush = 0L

    /** The day the pending counts were made on, which is the day they are written to. */
    private var pendingDay: String? = null

    /** Called on every status tick with the session's running totals. */
    @Synchronized
    fun observe(context: Context, uplinkTotal: Long, downlinkTotal: Long) {
        // Checked here rather than at the call site so nothing can record by another
        // route: off means no history is written at all.
        if (!AppPrefs.trafficStats(context)) return
        // A total smaller than the last means a fresh session, so it is the delta.
        val up = if (uplinkTotal >= lastUplinkTotal) uplinkTotal - lastUplinkTotal else uplinkTotal
        val down =
            if (downlinkTotal >= lastDownlinkTotal) downlinkTotal - lastDownlinkTotal else downlinkTotal
        lastUplinkTotal = uplinkTotal
        lastDownlinkTotal = downlinkTotal

        val now = System.currentTimeMillis()
        val today = dayFormat.format(now)
        // Yesterday's counts go to yesterday, before today's are added to them.
        if (pendingDay != null && pendingDay != today) flush(context)
        pendingUp += up
        pendingDown += down
        if (pendingDay == null && (pendingUp != 0L || pendingDown != 0L)) pendingDay = today

        if (now - lastFlush >= FLUSH_AFTER_MS) flush(context)
    }

    /** Writes what has accumulated and starts a new session's counting. */
    @Synchronized
    fun reset(context: Context) {
        flush(context)
        lastUplinkTotal = 0
        lastDownlinkTotal = 0
    }

    @Synchronized
    fun flush(context: Context) {
        lastFlush = System.currentTimeMillis()
        if (pendingUp == 0L && pendingDown == 0L) return

        val file = file(context)
        val root = runCatching { JSONObject(file.readText()) }.getOrElse { JSONObject() }
        val date = pendingDay ?: dayFormat.format(System.currentTimeMillis())
        val day = root.optJSONObject(date) ?: JSONObject()
        day.put("up", day.optLong("up") + pendingUp)
        day.put("down", day.optLong("down") + pendingDown)
        root.put(date, day)

        prune(root)
        // Kept until it is on disk: a write that failed is tried again with the next.
        runCatching { AtomicFiles.write(file, root.toString()) }.onSuccess {
            pendingUp = 0
            pendingDown = 0
            pendingDay = null
        }
    }

    private fun prune(root: JSONObject) {
        val cutoff = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, -KEEP_DAYS) }
        val oldest = dayFormat.format(cutoff.timeInMillis)
        // Dates are ISO, so a string comparison is a date comparison.
        root.keys().asSequence().filter { it < oldest }.toList().forEach(root::remove)
    }

    fun file(context: Context) = File(context.applicationContext.filesDir, "usage-history.json")
}
