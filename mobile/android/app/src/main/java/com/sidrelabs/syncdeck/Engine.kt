package com.sidrelabs.syncdeck

import com.sidrelabs.syncdeck.syncdeckengine.Syncdeckengine
import org.json.JSONObject
import java.io.File
import java.net.URL
import javax.net.ssl.HttpsURLConnection

internal fun json(vararg fields: Pair<String, Any>) =
    JSONObject().apply { fields.forEach { (key, value) -> put(key, value) } }

internal fun interface Engine {
    fun call(method: String, input: JSONObject): JSONObject
}

internal class Rclone(private val directory: File) : Engine {
    private val ready by lazy {
        Syncdeckengine.initialize()
        request("config/setpath", json("path" to File(directory, "rclone.conf").path))
    }

    override fun call(method: String, input: JSONObject): JSONObject {
        ready
        return request(method, input)
    }

    private fun request(method: String, input: JSONObject): JSONObject {
        val result = Syncdeckengine.rpc(method, input.toString())
        val data = JSONObject(result.output)
        if (result.status != 200L) throw IllegalStateException(data.optString("error"))
        return data
    }
}

internal class GraphFailure(val status: Int, val retry: Int = 0) : Exception("HTTP $status")

internal object OneDrive {
    private val hosts = mapOf("global" to "graph.microsoft.com", "de" to "graph.microsoft.de",
        "us" to "graph.microsoft.us", "cn" to "microsoftgraph.chinacloudapi.cn")
    private val safeID = Regex("[A-Za-z0-9!_-]+")
    private val legacy = Regex("^[A-Fa-f0-9]{16}!")

    private fun fetch(url: URL, access: String): JSONObject {
        val connection = url.openConnection() as HttpsURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 10000
            connection.readTimeout = 15000
            connection.setRequestProperty("Authorization", "Bearer $access")
            connection.setRequestProperty("Accept", "application/json")
            if (connection.responseCode != 200) {
                throw GraphFailure(connection.responseCode, connection.getHeaderFieldInt("Retry-After", 0))
            }
            return connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
        } finally {
            connection.disconnect()
        }
    }

    fun primary(config: JSONObject, get: (URL, String) -> JSONObject = ::fetch): JSONObject {
        require(config.optString("type") == "onedrive" && config.optString("tenant_url").isEmpty()
            && !config.optBoolean("client_credentials")) { "ONEDRIVE_SETUP" }
        val host = requireNotNull(hosts[config.optString("region").ifEmpty { "global" }]) { "ONEDRIVE_SETUP" }
        val token = JSONObject(config.getString("token")).optString("access_token")
        require(token.isNotBlank()) { "invalid_grant" }
        fun read(path: String) = get(URL("https://$host/v1.0/$path"), token)
        val drive = read("me/drive")
        val root = read("me/drive/root")
        val parent = root.optJSONObject("parentReference")
        val type = parent?.optString("driveType")?.takeIf { it.isNotBlank() } ?: drive.optString("driveType")
        val rootID = root.optString("id")
        require(rootID.isNotBlank() && type in setOf("personal", "business", "documentLibrary")) { "ONEDRIVE_SETUP" }
        val candidates = linkedSetOf(parent?.optString("driveId").orEmpty(), drive.optString("id"))
        if (type == "personal" && legacy.containsMatchIn(rootID)) candidates += rootID.substringBefore('!')
        for (id in candidates.filter { safeID.matches(it) }) {
            try {
                if (read("drives/$id/root").optString("id") == rootID) {
                    return json("drive_id" to id, "drive_type" to type)
                }
            } catch (e: GraphFailure) {
                if (e.status != 400 && e.status != 404) throw e
            }
        }
        error("ONEDRIVE_SETUP")
    }
}

internal fun problem(error: Throwable): Int {
    val message = error.message.orEmpty().lowercase()
    fun has(vararg items: String) = items.any { it in message }
    return when {
        has("auth_timeout") -> R.string.sd_sign_in_timed_out_try_again
        has("auth_cancelled") -> R.string.sd_stopped
        has("auth_busy", "address already in use") -> R.string.sd_another_sign_in_is_in_progress_close_it_and_retry
        has("429", "activitylimitreached", "throttledrequest") -> R.string.sd_too_many_requests_try_again_later
        error is java.io.IOException || has("no such host", "network is unreachable", "timeout", "connection refused", "timed out") ->
            R.string.sd_the_server_cannot_be_reached_check_the_internet_connection_and_the_address
        has("invalid_grant", "401", "invalidauthenticationtoken", "token expired") -> R.string.sd_the_sign_in_has_expired_sign_in_again_to_continue
        has("onedrive_setup", "rooturl not set", "objecthandle is invalid") ->
            R.string.sd_onedrive_could_not_open_this_drive_open_onedrive_in_your_browser_once_then_try_again
        has("403", "permission denied") -> R.string.sd_access_to_this_location_is_not_allowed
        else -> R.string.sd_something_went_wrong
    }
}
