package com.sidrelabs.syncdeck

import android.net.Uri
import android.os.Bundle
import android.text.format.Formatter
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.browser.customtabs.CustomTabsIntent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource as label
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import java.text.DateFormat
import java.util.Date

private val providers = mapOf("onedrive" to "OneDrive", "drive" to "Google Drive",
    "dropbox" to "Dropbox", "box" to "Box", "webdav" to "WebDAV")

class MainActivity : ComponentActivity() {
    private val deck get() = (application as SyncApp).deck

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val scheme = if (isSystemInDarkTheme()) darkColorScheme(primary = Color(0xFF5FD6B6),
                background = Color(0xFF0C1F1C), surface = Color(0xFF132B27),
                surfaceContainer = Color(0xFF18332F), secondaryContainer = Color(0xFF235448))
            else lightColorScheme(primary = Color(0xFF006B55), background = Color(0xFFF3F8F6),
                surface = Color.White, surfaceContainer = Color(0xFFE7F2EE), secondaryContainer = Color(0xFFBDF4E3))
            MaterialTheme(colorScheme = scheme) { Workspace(deck) }
        }
    }

    override fun onDestroy() {
        if (isFinishing) deck.authorization.cancel()
        super.onDestroy()
    }
}

@Composable
private fun Workspace(deck: Deck) {
    val clients by deck.clients.collectAsState()
    val profiles by deck.profiles.collectAsState()
    val ready by deck.ready.collectAsState()
    val signIn by deck.authorization.active.collectAsState()
    val notice by deck.notice.collectAsState()
    val checks by deck.checks.collectAsState()
    val history by deck.history.collectAsState()
    val jobs by deck.transfers.jobs.collectAsState()
    var showClients by rememberSaveable { mutableStateOf(false) }
    var query by rememberSaveable { mutableStateOf("") }
    var newClient by remember { mutableStateOf(false) }
    var editor by remember { mutableStateOf<Profile?>(null) }
    val snack = remember { SnackbarHostState() }
    LaunchedEffect(notice) {
        if (notice.isNotEmpty()) {
            snack.showSnackbar(notice)
            deck.notice.compareAndSet(notice, "")
        }
    }
    val scope = rememberCoroutineScope()
    val browser = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) {
        // Custom Tabs do not report the OAuth result. Only cancel a listener
        // still waiting after the browser was explicitly closed.
        val link = deck.authorization.active.value?.url
        if (link != null) scope.launch {
            delay(1000)
            if (deck.authorization.active.value?.url == link) deck.authorization.cancel()
        }
    }
    LaunchedEffect(signIn?.url) {
        val link = signIn?.url ?: return@LaunchedEffect
        if (deck.authorization.consume(link)) {
            try {
                browser.launch(CustomTabsIntent.Builder().build().intent.setData(Uri.parse(link)))
            }
            catch (_: android.content.ActivityNotFoundException) { deck.authorization.cancel() }
        }
    }
    val title = if (showClients) R.string.sd_clients else R.string.sd_profiles
    val create = if (showClients || clients.isEmpty()) R.string.sd_new_client else R.string.sd_new_profile
    fun add() {
        if (showClients || clients.isEmpty()) {
            showClients = true
            newClient = true
        } else editor = Profile(source = clients.first().name + ":", destination = clients.last().name + ":")
    }
    Scaffold(snackbarHost = { SnackbarHost(snack) }, bottomBar = {
        NavigationBar {
            for ((tab, icon) in listOf(R.string.sd_profiles to Icons.AutoMirrored.Filled.List, R.string.sd_clients to ImageVector.vectorResource(R.drawable.cloud))) {
                NavigationBarItem(selected = tab == title, onClick = {
                    showClients = tab == R.string.sd_clients
                    query = ""
                }, icon = { Icon(icon, null) }, label = { Text(label(tab)) })
            }
        }
    }) { insets ->
        LazyColumn(Modifier.fillMaxSize().padding(insets), contentPadding = PaddingValues(20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Image(painterResource(R.drawable.mark), null, Modifier.size(36.dp))
                    Spacer(Modifier.width(10.dp))
                    Text("SyncDeck", style = MaterialTheme.typography.titleLarge)
                    Spacer(Modifier.weight(1f))
                    FilledIconButton(onClick = ::add, enabled = ready && signIn == null) {
                        Icon(Icons.Default.Add, label(create))
                    }
                }
                Spacer(Modifier.height(20.dp))
                Text(label(title), style = MaterialTheme.typography.headlineLarge)
            }
            if (!ready) item { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            else if ((if (showClients) clients.isEmpty() else profiles.isEmpty())) {
                item {
                    SurfaceCard {
                        Text(label(if (showClients) R.string.sd_no_clients_yet else R.string.sd_no_profiles_yet),
                            style = MaterialTheme.typography.titleMedium)
                        Text(label(if (clients.isEmpty()) R.string.sd_no_clients_yet_start_by_adding_one
                            else R.string.sd_sync_a_folder))
                        Button(onClick = ::add, enabled = signIn == null) { Text(label(create)) }
                    }
                }
            } else {
                item {
                    OutlinedTextField(query, { query = it }, Modifier.fillMaxWidth(), singleLine = true,
                        shape = RoundedCornerShape(18.dp), leadingIcon = { Icon(Icons.Default.Search, null) },
                        placeholder = { Text(label(if (showClients) R.string.sd_search_clients else R.string.sd_search_profiles)) })
                }
                if (showClients) {
                    val matches = clients.filter { (it.name + " " + providers[it.type]).contains(query, true) }
                    if (matches.isEmpty()) item { Text(label(R.string.sd_client_not_found)) }
                    items(matches, key = { it.name }) { c ->
                        ClientCard(c, checks[c.name], deck, signIn == null && profiles.none { it.uses(c) && it.id in jobs })
                    }
                } else {
                    val matches = profiles.filter { (it.name + " " + it.source + " " + it.destination).contains(query, true) }
                    if (matches.isEmpty()) item { Text(label(R.string.sd_no_profiles_found)) }
                    items(matches, key = { it.id }) { p ->
                        ProfileCard(p, p.valid(clients), jobs[p.id], history[p.id], deck) { editor = p }
                    }
                }
            }
        }
    }
    if (newClient) ClientDialog(clients, { newClient = false }) { client, params ->
        newClient = false
        query = ""
        deck.connect(client, true, fields = params)
    }
    editor?.let { original ->
        ProfileEditor(original, clients, onClose = { editor = null }) {
            deck.save(it)
            editor = null
            query = ""
        }
    }
    signIn?.let { session ->
        AlertDialog(onDismissRequest = { deck.authorization.cancel() },
            title = { Text(session.client.name) },
            text = { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                LinearProgressIndicator(Modifier.fillMaxWidth())
                Text(label(when {
                    session.cancelling -> R.string.sd_stopping
                    session.url != null -> R.string.sd_waiting_for_sign_in
                    else -> R.string.sd_connecting
                }))
            } }, confirmButton = {
                TextButton(onClick = { deck.authorization.cancel() }, enabled = !session.cancelling) {
                    Text(label(R.string.sd_cancel))
                }
            })
    }
}

@Composable
private fun SurfaceCard(content: @Composable ColumnScope.() -> Unit) {
    Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(22.dp), tonalElevation = 1.dp) {
        Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp), content = content)
    }
}

@Composable
private fun ClientCard(c: Client, check: Check?, deck: Deck, editable: Boolean) {
    var deleting by remember { mutableStateOf(false) }
    SurfaceCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(c.name, style = MaterialTheme.typography.titleLarge)
                Text(providers[c.type] ?: c.type, color = MaterialTheme.colorScheme.primary)
            }
            IconButton(onClick = { deleting = true }, enabled = editable && check?.busy != true) {
                Icon(Icons.Default.Delete, label(R.string.sd_delete))
            }
        }
        check?.let {
            Text(it.message, color = if (it.ok || it.busy) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error)
        }
        OutlinedButton(onClick = { deck.test(c) }, enabled = editable && check?.busy != true) {
            Text(label(R.string.sd_test_connection))
        }
        if (c.type != "webdav") {
            TextButton(onClick = { deck.connect(c, false) }, enabled = editable && check?.busy != true) {
                Text(label(R.string.sd_sign_in_again))
            }
            if (c.type == "onedrive") TextButton(onClick = { deck.connect(c, false, refresh = false) },
                enabled = editable && check?.busy != true) { Text(label(R.string.sd_run_setup_again)) }
        }
    }
    if (deleting) ConfirmDelete(c.name, { deleting = false }) { deck.remove(c) }
}

@Composable
private fun ConfirmDelete(name: String, close: () -> Unit, remove: () -> Unit) {
    AlertDialog(onDismissRequest = close, title = { Text(label(R.string.sd_delete) + " · " + name + "?") },
        confirmButton = { TextButton(onClick = { close(); remove() }) {
            Text(label(R.string.sd_delete), color = MaterialTheme.colorScheme.error)
        } }, dismissButton = { TextButton(onClick = close) { Text(label(R.string.sd_cancel)) } })
}

@Composable
private fun Choice(title: String, value: String, values: List<String>, choose: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        OutlinedButton(onClick = { open = true }) {
            Text("$title · $value")
            Icon(Icons.Default.ArrowDropDown, null)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            values.forEachIndexed { index, text ->
                DropdownMenuItem(text = { Text(text) }, onClick = { open = false; choose(index) })
            }
        }
    }
}

@Composable
private fun ClientDialog(clients: List<Client>, close: () -> Unit, submit: (Client, org.json.JSONObject) -> Unit) {
    var type by remember { mutableStateOf("onedrive") }
    var name by remember { mutableStateOf("OneDrive") }
    var url by remember { mutableStateOf("") }
    var user by remember { mutableStateOf("") }
    var pass by remember { mutableStateOf("") }
    val valid = name.matches(Regex("[\\p{L}\\p{N}][\\p{L}\\p{N} ._+-]*")) && name == name.trim()
        && clients.none { it.name.equals(name, true) } &&
        (type != "webdav" || (url.startsWith("https://") && !Uri.parse(url).host.isNullOrEmpty()))
    AlertDialog(onDismissRequest = close, title = { Text(label(R.string.sd_new_client)) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Choice(label(R.string.sd_provider), providers.getValue(type), providers.values.toList()) {
                type = providers.keys.elementAt(it)
                name = providers.getValue(type)
            }
            OutlinedTextField(name, { name = it }, label = { Text(label(R.string.sd_name)) }, singleLine = true,
                isError = clients.any { it.name.equals(name, true) })
            if (type == "webdav") {
                OutlinedTextField(url, { url = it }, label = { Text("HTTPS") }, singleLine = true)
                OutlinedTextField(user, { user = it }, label = { Text(label(R.string.sd_user_name)) }, singleLine = true)
                OutlinedTextField(pass, { pass = it }, label = { Text(label(R.string.sd_password)) },
                    visualTransformation = PasswordVisualTransformation(), singleLine = true)
            }
        }
    }, confirmButton = { Button(enabled = valid, onClick = {
        val fields = if (type == "webdav") json("url" to url, "user" to user, "pass" to pass, "vendor" to "other") else json()
        submit(Client(name, type), fields)
    }) { Text(label(R.string.sd_connect)) } },
        dismissButton = { TextButton(onClick = close) { Text(label(R.string.sd_cancel)) } })
}

@Composable
private fun ProfileCard(p: Profile, valid: Boolean, job: Progress?, last: Record?, deck: Deck, edit: () -> Unit) {
    var deleting by remember { mutableStateOf(false) }
    var expanded by remember { mutableStateOf(false) }
    val context = LocalContext.current
    SurfaceCard {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(p.name, style = MaterialTheme.typography.titleLarge)
                Text(label(if (p.verify) R.string.sd_check else R.string.sd_copy),
                    color = MaterialTheme.colorScheme.primary)
            }
            IconButton(onClick = edit, enabled = job == null) { Icon(Icons.Default.Edit, label(R.string.sd_settings)) }
            IconButton(onClick = { deleting = true }, enabled = job == null) {
                Icon(Icons.Default.Delete, label(R.string.sd_delete_profile))
            }
        }
        Text(p.source + " → " + p.destination)
        if (!valid) Text(label(R.string.sd_client_not_found), color = MaterialTheme.colorScheme.error)
        if (job != null) {
            val percent = job.percent
            if (percent == null) LinearProgressIndicator(Modifier.fillMaxWidth())
            else LinearProgressIndicator(progress = { percent / 100f }, modifier = Modifier.fillMaxWidth())
            val size = Formatter.formatShortFileSize(context, job.bytes)
            val rate = Formatter.formatShortFileSize(context, job.speed)
            Text(listOfNotNull(percent?.let { "$it%" }, size, "$rate/s", job.eta.takeIf { it >= 0 }?.let { "$it s" }).joinToString(" · "))
            Text(label(R.string.sd_files) + " " + job.files + " · " + label(R.string.sd_errors) + " " + job.errors)
            TextButton(onClick = { expanded = !expanded }) { Text(label(R.string.sd_activity)) }
            if (expanded) Column(Modifier.heightIn(max = 220.dp).verticalScroll(rememberScrollState())) {
                job.events.entries.reversed().forEach { (name, state) ->
                    Text("$state   $name", style = MaterialTheme.typography.bodySmall)
                }
            }
            Button(onClick = { deck.transfers.stop(p.id) }, enabled = !job.stopping) {
                Text(label(if (job.stopping) R.string.sd_stopping else R.string.sd_stop))
            }
        } else {
            if (last != null) {
                val status = when (last.outcome) {
                    Outcome.STOPPED -> R.string.sd_stopped
                    Outcome.SUCCESS -> R.string.sd_last_run_succeeded
                    Outcome.FAILURE -> R.string.sd_last_run_failed
                }
                Text(label(status) + " · " + DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT)
                    .format(Date(last.time)), style = MaterialTheme.typography.bodySmall)
                if (last.message.isNotEmpty()) Text(last.message, color = MaterialTheme.colorScheme.error)
            }
            Button(onClick = { deck.start(p.id) }, enabled = valid) { Text(label(R.string.sd_run_now)) }
        }
    }
    if (deleting) ConfirmDelete(p.name, { deleting = false }) { deck.remove(p) }
}

@Composable
private fun Endpoint(title: String, path: String, clients: List<Client>, change: (String) -> Unit) {
    val directory = path.substringAfter(':')
    val name = path.substringBefore(':')
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Choice(title, name, clients.map { it.name }) { change(clients[it].name + ":" + directory) }
        OutlinedTextField(directory, { change("$name:$it") }, singleLine = true,
            label = { Text(label(R.string.sd_folder_name)) }, modifier = Modifier.fillMaxWidth())
    }
}

@Composable
private fun ProfileEditor(original: Profile, clients: List<Client>, onClose: () -> Unit, save: (Profile) -> Unit) {
    var p by remember(original) { mutableStateOf(original) }
    val intervals = listOf(0, 15, 30, 60, 360, 1440)
    val choices = listOf(label(R.string.sd_manual), label(R.string.sd_15_min), label(R.string.sd_30_min),
        label(R.string.sd_hourly), label(R.string.sd_6_hours), label(R.string.sd_daily))
    AlertDialog(onDismissRequest = onClose, title = { Text(label(R.string.sd_profile_name)) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(p.name, { p = p.copy(name = it) }, singleLine = true, label = { Text(label(R.string.sd_name)) })
            Endpoint(label(R.string.sd_source), p.source, clients) { p = p.copy(source = it) }
            TextButton(onClick = { p = p.copy(source = p.destination, destination = p.source) }) {
                Text(label(R.string.sd_swap_source_and_destination))
            }
            Endpoint(label(R.string.sd_destination), p.destination, clients) { p = p.copy(destination = it) }
            val modes = listOf(label(R.string.sd_copy), label(R.string.sd_check))
            Choice(label(R.string.sd_sync_mode), modes[if (p.verify) 1 else 0], modes) { p = p.copy(verify = it == 1) }
            Text(label(if (p.verify) R.string.sd_compares_source_and_destination_without_writing_anything_and_reports_the_differences
                else R.string.sd_changed_files_can_replace_files_at_the_destination),
                style = MaterialTheme.typography.bodySmall)
            Choice(label(R.string.sd_schedule), choices[intervals.indexOf(p.minutes)], choices) {
                p = p.copy(minutes = intervals[it])
            }
            if (p != original) TextButton(onClick = { p = original }) { Text(label(R.string.sd_undo_changes)) }
        }
    }, confirmButton = { Button(onClick = { save(p) }, enabled = p.valid(clients)) { Text(label(R.string.sd_ok)) } },
        dismissButton = { TextButton(onClick = onClose) { Text(label(R.string.sd_cancel)) } })
}
