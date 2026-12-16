package com.sidrelabs.syncdeck

import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class WorkspaceTest {
    private val config get() = json("type" to "onedrive", "token" to json("access_token" to "mock").toString())

    @Test fun primaryIsVerifiedAndArchiveIsNeverUsed() {
        val paths = mutableListOf<String>()
        val drive = OneDrive.primary(config) { url, _ ->
            assertEquals("graph.microsoft.com", url.host)
            paths += url.path
            when (url.path) {
                "/v1.0/me/drive" -> json("id" to "actual", "driveType" to "business")
                "/v1.0/me/drive/root" -> json("id" to "root", "parentReference" to json("driveId" to "b!alias"))
                "/v1.0/drives/b!alias/root" -> json("id" to "other")
                "/v1.0/drives/actual/root" -> json("id" to "root")
                else -> error("unexpected")
            }
        }
        assertEquals("actual", drive.getString("drive_id"))
        assertEquals(4, paths.size)
    }

    @Test fun legacyPersonalIdRequiresTheSameRoot() {
        val id = "0123456789ABCDEF"
        val drive = OneDrive.primary(config) { url, _ ->
            when (url.path) {
                "/v1.0/me/drive" -> json("id" to "b!alias", "driveType" to "personal")
                "/v1.0/drives/b!alias/root" -> throw GraphFailure(400)
                else -> json("id" to "$id!101")
            }
        }
        assertEquals(id, drive.getString("drive_id"))
    }

    @Test fun unsupportedHostAndMismatchedRootsFailClosed() {
        assertThrows(IllegalArgumentException::class.java) {
            OneDrive.primary(config.put("region", "bad.example")) { _, _ -> error("network called") }
        }
        assertThrows(IllegalStateException::class.java) {
            OneDrive.primary(config) { url, _ ->
                json("id" to if (url.path.contains("drives/")) "wrong" else "primary", "driveType" to "personal")
            }
        }
    }

    @Test fun throttleDoesNotPromptForSignIn() {
        assertNotEquals(problem(GraphFailure(401)), problem(GraphFailure(429)))
        assertNotEquals(problem(GraphFailure(401)), problem(Exception("couldn't fetch token: no such host")))
    }

    @Test fun delayedProgressCannotUndoCompletion() {
        val done = json("transferred" to JSONArray().put(json("name" to "file")))
        val active = json("transferring" to JSONArray().put(json("name" to "file", "percentage" to 15)))
        val p = Progress(40, 100, 25).merge(json(), done).merge(active, json())
        assertEquals(40, p.percent)
        assertEquals(25L, p.speed)
        assertEquals("✓", p.events["file"])
    }

    @Test fun validateProfileAndSchedule() {
        val p = Profile(name = "work", source = "a:home", destination = "b:work", minutes = 15)
        val clients = listOf(Client("a", "drive"), Client("b", "onedrive"))
        assertTrue(p.valid(clients))
        assertFalse(p.valid(clients.take(1)))
        assertFalse(p.copy(destination = "a:home/files").valid(clients))
        assertFalse(p.due(500L, 600L))
        assertTrue(p.due(500L, 900500L))
        assertEquals(p, Profile.decode(p.encode()))
    }

    @Test fun cancelRetainsListenerUntilShutdownAndAllowsRetry() = runBlocking {
        val release = CountDownLatch(1)
        val first = AtomicInteger()
        val link = "http://127.0.0.1:53682/auth?state=test"
        val auth = Authorization(Engine { method, _ ->
            when (method) {
                "config/create" -> {
                    if (first.incrementAndGet() == 1) check(release.await(5, TimeUnit.SECONDS))
                    json()
                }
                "config/oauthstop" -> { release.countDown(); json() }
                else -> json("status" to "running", "authUrl" to link)
            }
        })
        val c = Client("test", "drive")
        val owner = async { runCatching { auth.configure(c, true, true) }.exceptionOrNull() }
        withTimeout(3000) { auth.active.first { it?.url != null } }
        assertTrue(auth.consume(link))
        assertFalse(auth.consume(link))
        auth.cancel()
        val duplicate = runCatching { auth.configure(c, true, true) }.exceptionOrNull()
        assertEquals("AUTH_BUSY", duplicate?.message)
        assertEquals("AUTH_CANCELLED", owner.await()?.message)
        auth.configure(c, true, true)
        assertNull(auth.active.value)
    }

    @Test fun timeoutStopsAbandonedLogin() = runBlocking {
        val release = CountDownLatch(1)
        val auth = Authorization(Engine { method, _ ->
            when (method) {
                "config/create" -> { check(release.await(5, TimeUnit.SECONDS)); json() }
                "config/oauthstop" -> { release.countDown(); json() }
                else -> json("status" to "running", "authUrl" to "http://127.0.0.1:53682/auth?state=x")
            }
        }, 10)
        val e = runCatching { auth.configure(Client("c", "box"), true, true) }.exceptionOrNull()
        assertEquals("AUTH_TIMEOUT", e?.message)
        assertNull(auth.active.value)
    }

    @Test fun concurrentRunsDoNotMixOrReleaseEachOther() = runBlocking {
        val started = AtomicInteger()
        val stopped = AtomicInteger()
        val transfers = Transfers(Engine { method, input ->
            when (method) {
                "sync/copy" -> json("jobid" to started.incrementAndGet())
                "job/status" -> json("finished" to (stopped.get() != 0), "success" to true)
                "job/stop" -> { stopped.set(input.getInt("jobid")); json() }
                "core/stats" -> json("bytes" to input.getString("group").substringAfter('/').toInt())
                else -> json()
            }
        })
        val outcomes = mutableMapOf<String, Outcome>()
        suspend fun run(id: String) = transfers.run(id, { Profile(id) }) { result, _ -> outcomes[id] = result }
        val a = launch { run("a") }
        val b = launch { run("b") }
        withTimeout(2000) { transfers.jobs.first { it.size == 2 } }
        run("a")
        assertEquals(2, started.get())
        assertEquals(1L, transfers.jobs.value["a"]?.bytes)
        assertEquals(2L, transfers.jobs.value["b"]?.bytes)
        transfers.stop("a")
        joinAll(a, b)
        assertEquals(1, stopped.get())
        assertEquals(mapOf("a" to Outcome.STOPPED, "b" to Outcome.SUCCESS), outcomes)
        assertTrue(transfers.jobs.value.isEmpty())
    }
    @Test fun reauthorizationKeepsSelectedLibrary() = runBlocking {
        val auth = Authorization(Engine { method, input ->
            when (method) {
                "config/get" -> json("drive_id" to "my-library")
                "config/update" -> when (input.getJSONObject("opt").optString("state")) {
                    "" -> json("State" to "choose_type_done", "Option" to json("Name" to "config_type"))
                    "driveid_final" -> {
                        assertEquals("my-library", input.getJSONObject("opt").getString("result"))
                        json("State" to "driveid_final_end", "Option" to json("Name" to "config_drive_ok"))
                    }
                    "driveid_final_end" -> json()
                    else -> error("Unexpected state")
                }
                else -> json()
            }
        })
        auth.configure(Client("test", "onedrive"), create = false, refresh = true)
        assertNull(auth.active.value)
    }

    @Test fun failureReleasesProfileAndCapsActivity() = runBlocking {
        val transfers = Transfers(Engine { _, _ -> error("unavailable") })
        var failures = 0
        repeat(2) {
            transfers.run("a", { Profile("a") }) { result, _ -> if (result == Outcome.FAILURE) failures++ }
        }
        assertEquals(2, failures)
        assertTrue(transfers.jobs.value.isEmpty())
        val recent = JSONArray()
        repeat(250) { recent.put(json("name" to "file-$it")) }
        val events = Progress().merge(json(), json("transferred" to recent)).events
        assertEquals(200, events.size)
        assertEquals("file-50", events.keys.first())
    }
}
