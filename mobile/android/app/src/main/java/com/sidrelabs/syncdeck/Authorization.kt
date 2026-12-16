package com.sidrelabs.syncdeck

import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import java.util.concurrent.atomic.AtomicBoolean
import org.json.JSONObject

internal data class Client(val name: String, val type: String)
internal data class SignIn(val client: Client, val url: String? = null, val cancelling: Boolean = false)

internal class Authorization(private val engine: Engine, private val timeoutMs: Long = 300_000) {
    val active = MutableStateFlow<SignIn?>(null)
    private val allowed = Regex("""http://127\.0\.0\.1:53682/auth\?state=[a-zA-Z0-9_-]+""")
    private val cancelled = AtomicBoolean(false)

    @Volatile private var presented: String? = null

    @Synchronized fun consume(url: String): Boolean {
        if (url != active.value?.url || presented == url) return false
        presented = url
        return true
    }

    fun cancel() {
        val session = active.value ?: return
        cancelled.set(true)
        active.compareAndSet(session, session.copy(cancelling = true, url = null))
    }

    // One loopback listener for the whole engine. Keep ownership until the
    // blocking config RPC has returned, including after a browser cancellation.
    suspend fun configure(client: Client, create: Boolean, refresh: Boolean, fields: JSONObject = JSONObject()) {
        val session = SignIn(client)
        check(active.compareAndSet(null, session)) { "AUTH_BUSY" }
        cancelled.set(false)
        var createdHere = false
        try {
            withContext(Dispatchers.IO) {
                if (create) {
                    check(!engine.call("config/dump", JSONObject()).has(client.name)) { "AUTH_BUSY" }
                    createdHere = true
                }
                val deadline = System.nanoTime() + timeoutMs * 1_000_000
                val result = async { runCatching { setup(client, create, refresh, fields) } }
                var timeout = false
                var opened = false
                while (!result.isCompleted) {
                    val status = engine.call("config/oauthstatus", JSONObject())
                    val url = status.optString("authUrl")
                    if (status.optString("status") == "running") {
                        timeout = timeout || System.nanoTime() >= deadline
                        if (cancelled.get() || timeout || !allowed.matches(url)) {
                            if (!timeout) cancelled.set(true)
                            runCatching { engine.call("config/oauthstop", JSONObject()) }
                        } else if (!opened) {
                            opened = true
                            active.compareAndSet(session, session.copy(url = url))
                        }
                    } else if (opened) {
                        active.value = session
                    }
                    delay(150)
                }
                val outcome = result.await()
                if (timeout) error("AUTH_TIMEOUT")
                if (cancelled.get()) error("AUTH_CANCELLED")
                outcome.getOrThrow()
            }
        } catch (e: Exception) {
            if (createdHere && client.type != "webdav") withContext(NonCancellable + Dispatchers.IO) {
                val key = json("name" to client.name)
                runCatching {
                    val section = engine.call("config/get", key)
                    if (section.optString("type") == client.type && section.optString("token").isBlank()) {
                        engine.call("config/delete", key)
                    }
                }
            }
            throw e
        } finally {
            presented = null
            active.value = null
        }
    }

    private fun setup(client: Client, create: Boolean, refresh: Boolean, fields: JSONObject) {
        val (name, type) = client
        val defaults = json("config_is_local" to "true", "config_auth_no_browser" to "true",
            "config_refresh_token" to refresh.toString())
        defaults.keys().forEach { fields.put(it, defaults.get(it)) }
        val input = json("name" to name, "parameters" to fields,
            "opt" to json("nonInteractive" to true, "obscure" to true))
        if (create) input.put("type", type)
        var response = engine.call(if (create) "config/create" else "config/update", input)
        repeat(12) {
            check(response.optString("Error").isBlank()) { response.optString("Error") }
            val state = response.optString("State")
            if (state.isEmpty()) return
            val key = response.optJSONObject("Option")?.optString("Name")
            var parameters = defaults
            var next = state
            val answer = when (key) {
                "config_type" -> {
                    check(type == "onedrive")
                    val config = engine.call("config/get", json("name" to name))
                    val drive = config.optString("drive_id")
                    if (!create && refresh && drive.isNotEmpty()) {
                        require(drive.matches(Regex("[A-Za-z0-9!_-]+"))) { "ONEDRIVE_SETUP" }
                        next = "driveid_final"
                        drive
                    } else {
                        parameters = OneDrive.primary(config)
                        next = "driveid_final_end"
                        "true"
                    }
                }
                "config_shared_client_id", "config_is_local", "config_drive_ok" -> "true"
                "config_change_team_drive" -> "false"
                "config_refresh_token" -> refresh.toString()
                else -> error("Unsupported setup step")
            }
            response = engine.call("config/update", json("name" to name, "parameters" to parameters,
                "opt" to json("nonInteractive" to true, "continue" to true, "state" to next, "result" to answer)))
        }
        error("Incomplete setup")
    }
}
