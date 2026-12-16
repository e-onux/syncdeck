package com.sidrelabs.syncdeck

import android.app.Application
import android.content.Context
import androidx.work.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import org.json.JSONObject
import java.util.concurrent.TimeUnit

internal data class Check(val message: String, val busy: Boolean = false, val ok: Boolean = false)

class SyncApp : Application() {
    internal val deck by lazy { Deck(this) }
}

internal class Deck(private val app: Application) {
    private val engine = Rclone(app.noBackupFilesDir)
    private val prefs = app.getSharedPreferences("workspace", Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    val authorization = Authorization(engine)
    val transfers = Transfers(engine)
    val clients = MutableStateFlow<List<Client>>(emptyList())
    val profiles = MutableStateFlow(prefs.all.filterKeys { it.startsWith("profile/") }.values.mapNotNull {
        runCatching { Profile.decode(JSONObject(it as String)) }.getOrNull()
    }.sortedBy { it.name })
    val history = MutableStateFlow(profiles.value.mapNotNull { p ->
        prefs.getString("last/" + p.id, null)?.let {
            val obj = JSONObject(it)
            p.id to Record(obj.getLong("time"), Outcome.valueOf(obj.getString("outcome")), obj.optString("message"))
        }
    }.toMap())
    val checks = MutableStateFlow<Map<String, Check>>(emptyMap())
    val notice = MutableStateFlow("")
    val ready = MutableStateFlow(false)

    init {
        scope.launch {
            try {
                go.Seq.setContext(app)
                reload()
                ready.value = true
            } catch (e: Exception) {
                notice.value = app.getString(R.string.sd_syncdeck_engine_is_not_running)
            }
        }
    }

    private fun reload() {
        val data = engine.call("config/dump", JSONObject())
        clients.value = data.keys().asSequence().map {
            Client(it, data.getJSONObject(it).getString("type"))
        }.sortedBy { it.name }.toList()
    }

    private fun describe(e: Throwable): String {
        val message = app.getString(problem(e))
        return if (e is GraphFailure && e.retry > 0) message + " (" + e.retry + "s)" else message
    }

    fun connect(client: Client, create: Boolean, refresh: Boolean = true, fields: JSONObject = JSONObject()) {
        scope.launch {
            try {
                if (create && clients.value.any { it.name.equals(client.name, true) }) return@launch
                authorization.configure(client, create, refresh, fields)
                reload()
                test(client)
            } catch (e: Exception) {
                runCatching { reload() }
                notice.value = describe(e)
            }
        }
    }

    fun test(client: Client) {
        val name = client.name
        if (checks.value[name]?.busy == true) return
        checks.update { it + (name to Check(app.getString(R.string.sd_connecting), busy = true)) }
        scope.launch {
            val state = try {
                engine.call("operations/list", json("fs" to "$name:", "remote" to "",
                    "opt" to json("dirsOnly" to true, "noModTime" to true)))
                val quota = runCatching { engine.call("operations/about", json("fs" to "$name:")) }.getOrNull()
                val free = quota?.optLong("free", -1) ?: -1
                val suffix = if (free >= 0) " · " + app.getString(R.string.sd_free) + " " +
                    android.text.format.Formatter.formatShortFileSize(app, free) else ""
                Check(app.getString(R.string.sd_connected) + suffix, ok = true)
            } catch (e: Exception) {
                Check(describe(e))
            }
            checks.update { it + (name to state) }
        }
    }

    fun remove(client: Client) {
        if (profiles.value.any { it.id in transfers.jobs.value && it.uses(client) }) return
        scope.launch {
            try {
                engine.call("config/delete", json("name" to client.name))
                checks.update { it - client.name }
                reload()
            } catch (e: Exception) { notice.value = describe(e) }
        }
    }

    fun save(p: Profile) {
        if (!p.valid(clients.value) || p.id in transfers.jobs.value) return
        prefs.edit().putString("profile/" + p.id, p.encode().toString()).apply()
        profiles.update { all -> (all.filterNot { it.id == p.id } + p).sortedBy { it.name } }
        val wm = WorkManager.getInstance(app)
        if (p.minutes == 0) wm.cancelUniqueWork(p.id)
        else {
            val request = PeriodicWorkRequestBuilder<SyncWorker>(p.minutes.toLong(), TimeUnit.MINUTES)
                .setInputData(workDataOf("profile" to p.id))
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            wm.enqueueUniquePeriodicWork(p.id, ExistingPeriodicWorkPolicy.UPDATE, request)
        }
    }

    fun remove(p: Profile) {
        if (p.id in transfers.jobs.value) return
        WorkManager.getInstance(app).cancelUniqueWork(p.id)
        prefs.edit().remove("profile/" + p.id).remove("last/" + p.id).apply()
        profiles.update { all -> all.filterNot { it.id == p.id } }
        history.update { it - p.id }
    }

    fun start(id: String) { scope.launch { run(id, scheduled = false) } }

    suspend fun run(id: String, scheduled: Boolean) = transfers.run(id, {
        profiles.value.firstOrNull { profile ->
            profile.id == id && profile.valid(clients.value) &&
                (!scheduled || profile.due(history.value[id]?.time ?: 0L, System.currentTimeMillis()))
        }
    }) { outcome, error ->
        val record = Record(System.currentTimeMillis(), outcome,
            if (outcome == Outcome.FAILURE && error != null) describe(error) else "")
        prefs.edit().putString("last/$id", json("time" to record.time, "outcome" to outcome.name,
            "message" to record.message).toString()).commit()
        history.update { it + (id to record) }
    }
}

internal fun Profile.uses(client: Client) =
    source.startsWith(client.name + ":") || destination.startsWith(client.name + ":")

class SyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val deck = (applicationContext as SyncApp).deck
        val id = inputData.getString("profile") ?: return@withContext Result.failure()
        withTimeoutOrNull(30_000) { deck.ready.first { it } } ?: return@withContext Result.retry()
        deck.run(id, scheduled = true)
        Result.success()
    }
}
