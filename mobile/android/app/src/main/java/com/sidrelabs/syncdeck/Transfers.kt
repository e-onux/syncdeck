package com.sidrelabs.syncdeck

import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.update
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

internal data class Profile(
    val id: String = UUID.randomUUID().toString(),
    val name: String = "",
    val source: String = "",
    val destination: String = "",
    val verify: Boolean = false,
    val minutes: Int = 0
) {
    fun valid(clients: List<Client>): Boolean {
        fun validPath(path: String) = ':' in path && clients.any { it.name == path.substringBefore(':') }
            && !path.substringAfter(':').startsWith("/") && path.split(':', '/').none { it == ".." || it == "." }
        val a = source.trimEnd('/')
        val b = destination.trimEnd('/')
        return name.isNotBlank() && validPath(source) && validPath(destination) && a != b &&
            (a.substringBefore(':') != b.substringBefore(':') ||
                (a.substringAfter(':').isNotEmpty() && b.substringAfter(':').isNotEmpty() &&
                    !a.startsWith("$b/") && !b.startsWith("$a/")))
    }

    fun due(last: Long, now: Long) = minutes > 0 && now - last >= minutes * 60_000L
    fun encode() = json("id" to id, "name" to name, "source" to source, "destination" to destination,
        "verify" to verify, "minutes" to minutes)
    companion object {
        fun decode(obj: JSONObject) = Profile(obj.getString("id"), obj.getString("name"),
            obj.getString("source"), obj.getString("destination"), obj.optBoolean("verify"), obj.optInt("minutes"))
    }
}

internal data class Progress(
    val bytes: Long = 0, val total: Long = 0, val speed: Long = 0, val files: Int = 0,
    val errors: Int = 0, val eta: Int = -1, val stopping: Boolean = false,
    val events: Map<String, String> = emptyMap()
) {
    val percent get() = if (total > 0) (100.0 * bytes / total).toInt().coerceIn(0, 100) else null

    fun merge(stats: JSONObject, transferred: JSONObject): Progress {
        val lines = LinkedHashMap(events)
        fun collect(data: JSONObject, key: String, finished: Boolean) {
            val array = data.optJSONArray(key) ?: return
            for (index in 0 until array.length()) {
                val item = array.getJSONObject(index)
                val path = item.optString("name")
                if (path.isEmpty() || item.optBoolean("checked")) continue
                if (!finished && lines[path] in setOf("✓", "✕")) continue
                lines.remove(path)
                lines[path] = when {
                    !finished -> item.optInt("percentage").coerceIn(0, 100).toString() + "%"
                    !item.isNull("error") && item.optString("error").isNotEmpty() -> "✕"
                    else -> "✓"
                }
                if (lines.size > 200) lines.remove(lines.keys.first())
            }
        }
        collect(stats, "transferring", false)
        collect(transferred, "transferred", true)
        return copy(bytes = stats.optLong("bytes", bytes), total = stats.optLong("totalBytes", total),
            speed = stats.optLong("speed", speed), files = stats.optInt("transfers", files),
            errors = stats.optInt("errors", errors), eta = stats.optInt("eta", eta), events = lines)
    }
}

internal enum class Outcome { SUCCESS, FAILURE, STOPPED }
internal data class Record(val time: Long, val outcome: Outcome, val message: String)

internal class Transfers(private val engine: Engine) {
    private val owned = ConcurrentHashMap.newKeySet<String>()
    val jobs = MutableStateFlow<Map<String, Progress>>(emptyMap())

    private fun update(id: String, change: (Progress) -> Progress) = jobs.update { all ->
        all[id]?.let { all + (id to change(it)) } ?: all
    }

    fun stop(id: String) = update(id) { it.copy(stopping = true) }

    // Both UI and WorkManager enter here. Load the latest profile only after
    // acquiring its slot, and save the result before releasing that slot.
    suspend fun run(id: String, load: () -> Profile?, finish: (Outcome, Throwable?) -> Unit) {
        if (!owned.add(id)) return
        var job: Long? = null
        try {
            val p = load() ?: return
            jobs.update { it + (id to Progress()) }
            var failure: Throwable? = null
            try {
                val params = json("_async" to true, "srcFs" to p.source, "dstFs" to p.destination)
                val method = if (p.verify) "operations/check" else "sync/copy"
                job = engine.call(method, params).getLong("jobid")
                val group = json("group" to "job/$job")
                val target = json("jobid" to job)
                var sentStop = false
                while (true) {
                    if (jobs.value[id]?.stopping == true && !sentStop) {
                        engine.call("job/stop", target)
                        sentStop = true
                    }
                    val status = engine.call("job/status", target)
                    val stats = engine.call("core/stats", group)
                    val events = engine.call("core/transferred", group)
                    update(id) { it.merge(stats, events) }
                    if (status.optBoolean("finished")) {
                        job = null
                        runCatching { engine.call("core/stats-delete", group) }
                        check(status.optBoolean("success") && (!p.verify ||
                            status.optJSONObject("output")?.optBoolean("success") == true)) {
                            status.optString("error").ifBlank { stats.optString("lastError") }
                        }
                        break
                    }
                    delay(500)
                }
            } catch (e: Exception) {
                failure = e
                job?.let { target -> runCatching { engine.call("job/stop", json("jobid" to target)) } }
            }
            val outcome = when {
                jobs.value[id]?.stopping == true || failure is CancellationException -> Outcome.STOPPED
                failure != null -> Outcome.FAILURE
                else -> Outcome.SUCCESS
            }
            finish(outcome, failure)
            if (failure is CancellationException) throw failure
        } finally {
            jobs.update { it - id }
            owned.remove(id)
        }
    }
}
