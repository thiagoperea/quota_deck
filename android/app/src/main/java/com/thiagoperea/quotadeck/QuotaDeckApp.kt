package com.thiagoperea.quotadeck

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.updateAll
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.NumberFormat
import java.time.Duration
import java.time.Instant
import java.util.Locale

private val Green = Color(0xFF3DDC97)
private val Yellow = Color(0xFFE0A100)
private val Red = Color(0xFFE5484D)

private val Colors = darkColorScheme(
    primary = Green,
    onPrimary = Color(0xFF0F1115),
    background = Color(0xFF0F1115),
    surface = Color(0xFF0F1115),
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun QuotaDeckApp(
    repository: Repository,
    pendingCode: String?,
    scanError: String?,
    onCodeHandled: () -> Unit,
    onScan: () -> Unit,
) {
    var pairing by remember { mutableStateOf(repository.pairing()) }
    var snapshot by remember { mutableStateOf(pairing?.let(repository::cached)) }
    var error by remember { mutableStateOf<String?>(null) }
    var refreshing by remember { mutableStateOf(false) }
    var now by remember { mutableStateOf(Instant.now()) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current.applicationContext

    /** Widget e ciclo em segundo plano acompanham o que a tela sabe. */
    suspend fun syncBackground() {
        RefreshWorker.sync(context, pairing != null)
        QuotaWidget().updateAll(context)
    }

    fun refresh() {
        val current = pairing ?: return
        scope.launch {
            refreshing = true
            val result = withContext(Dispatchers.IO) { runCatching { repository.refresh(current) } }
            // O pareamento pode ter mudado durante a busca.
            if (current === pairing) {
                result.onSuccess { snapshot = it; error = null }
                result.onFailure {
                    error = if (it is UnsupportedVersionException) {
                        "O PC usa uma versão mais nova. Atualize este app."
                    } else {
                        "Sem conexão com o servidor."
                    }
                }
            }
            now = Instant.now()
            refreshing = false
            syncBackground()
        }
    }

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { refresh() }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000)
            now = Instant.now()
        }
    }

    MaterialTheme(colorScheme = Colors) {
        Surface(Modifier.fillMaxSize()) {
            val current = pairing
            if (current == null) {
                PairScreen(scanError ?: error, onScan)
            } else {
                PullToRefreshBox(
                    isRefreshing = refreshing,
                    onRefresh = ::refresh,
                    modifier = Modifier.safeDrawingPadding(),
                ) {
                    QuotaList(snapshot, error, now) {
                        repository.unpair()
                        pairing = null
                        snapshot = null
                        error = null
                        scope.launch { syncBackground() }
                    }
                }
            }
        }
        if (pendingCode != null) {
            val current = pairing
            val scanned = remember(pendingCode) { runCatching { Pairing.parse(pendingCode) } }
            val host = scanned.getOrNull()?.host
            AlertDialog(
                onDismissRequest = onCodeHandled,
                title = { Text(if (host == null) "Código não reconhecido" else "Parear com este PC?") },
                text = {
                    Text(
                        if (host == null) {
                            "Leia o QR code da tela \"Ver no celular\" do QuotaDeck."
                        } else {
                            if (current == null) {
                                "As quotas virão de $host."
                            } else {
                                "As quotas virão de $host e substituem o pareamento atual."
                            }
                        },
                    )
                },
                confirmButton = {
                    TextButton(onClick = {
                        if (host != null) {
                            repository.pair(pendingCode)
                            pairing = repository.pairing()
                            snapshot = null
                            error = null
                            refresh()
                        }
                        onCodeHandled()
                    }) { Text(if (host == null) "Fechar" else "Parear") }
                },
                dismissButton = if (host == null) null else {
                    { TextButton(onClick = onCodeHandled) { Text("Cancelar") } }
                },
            )
        }
    }
}

@Composable
private fun PairScreen(error: String?, onScan: () -> Unit) {
    Column(
        Modifier.fillMaxSize().safeDrawingPadding().padding(32.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("QuotaDeck", style = MaterialTheme.typography.headlineMedium)
        Spacer(Modifier.height(12.dp))
        Text(
            "No computador, abra Configurações → Ver no celular e leia o QR code.",
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(24.dp))
        Button(onClick = onScan) { Text("Ler QR code") }
        if (error != null) {
            Spacer(Modifier.height(16.dp))
            Text(error, color = Red, textAlign = TextAlign.Center)
        }
    }
}

@Composable
private fun QuotaList(snapshot: Snapshot?, error: String?, now: Instant, onUnpair: () -> Unit) {
    var confirmUnpair by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
            Text("QuotaDeck", style = MaterialTheme.typography.titleLarge)
            val age = snapshot?.let { Duration.between(it.generatedAt, now) }
            Text(
                when {
                    age == null -> "Nenhuma leitura ainda."
                    age > Duration.ofHours(2) -> "O PC parou de enviar há ${span(age)}."
                    else -> "Atualizado há ${span(age)}"
                },
                color = if (age != null && age > Duration.ofHours(2)) Yellow else Color.Gray,
                style = MaterialTheme.typography.bodySmall,
            )
            if (error != null) Text(error, color = Red, style = MaterialTheme.typography.bodySmall)
        }
        LazyColumn(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
            items(snapshot?.providers.orEmpty(), key = { it.id }) { ProviderBlock(it, now) }
            item {
                val context = LocalContext.current
                val scope = rememberCoroutineScope()
                TextButton(onClick = {
                    scope.launch {
                        GlanceAppWidgetManager(context)
                            .requestPinGlanceAppWidget(QuotaWidgetReceiver::class.java)
                    }
                }) { Text("Adicionar widget à tela inicial") }
                TextButton(onClick = { confirmUnpair = true }) { Text("Desparear") }
            }
        }
    }
    if (confirmUnpair) {
        AlertDialog(
            onDismissRequest = { confirmUnpair = false },
            title = { Text("Desparear este celular?") },
            text = { Text("Para ver as quotas de novo será preciso ler o QR code.") },
            confirmButton = {
                TextButton(onClick = { confirmUnpair = false; onUnpair() }) { Text("Desparear") }
            },
            dismissButton = {
                TextButton(onClick = { confirmUnpair = false }) { Text("Cancelar") }
            },
        )
    }
}

@Composable
private fun ProviderBlock(provider: Provider, now: Instant) {
    Column(Modifier.fillMaxWidth().padding(top = 14.dp)) {
        Text(
            providerName(provider.id),
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
        )
        val note = provider.errorCode?.let(::errorText)
            ?: "dado desatualizado".takeIf { provider.stale }
        if (note != null) Text(note, color = Yellow, style = MaterialTheme.typography.bodySmall)
        var group: String? = null
        for (window in provider.windows.sortedByGroup()) {
            if (window.group != null && window.group != group) {
                Text(
                    window.group,
                    Modifier.padding(top = 6.dp),
                    color = Color.Gray,
                    style = MaterialTheme.typography.labelMedium,
                )
            }
            group = window.group
            WindowRow(window, now)
        }
    }
}

private fun errorText(code: String) = when (code) {
    "AUTH_MISSING" -> "Sem login no computador."
    "AUTH_EXPIRED" -> "Login expirado no computador."
    "PERMISSION_DENIED", "CREDENTIAL_UNREADABLE" -> "O PC não conseguiu ler a credencial."
    "NETWORK" -> "O PC não conseguiu falar com o provedor."
    "RATE_LIMITED" -> "Muitas consultas; o PC vai tentar mais tarde."
    "PROVIDER_NOT_RUNNING" -> "Aplicativo fechado no computador."
    else -> "O PC não conseguiu ler este provedor."
}

/** O PC manda por duração; aqui só junta as janelas do mesmo grupo. */
private fun List<Window>.sortedByGroup() = groupBy { it.group }.values.flatten()

@Composable
private fun WindowRow(window: Window, now: Instant) {
    val reset = window.resetsAt
    val expired = reset != null && reset <= now
    val percent = NumberFormat.getNumberInstance(Locale.forLanguageTag("pt-BR"))
        .apply { maximumFractionDigits = 1 }
        .format(window.usedPercent) + "%"
    Column(Modifier.padding(top = 6.dp)) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            Text(window.label, Modifier.weight(1f))
            Text(
                when {
                    reset == null -> ""
                    expired -> "já passou do reset"
                    else -> "reset em ${span(Duration.between(now, reset))}"
                },
                Modifier.padding(horizontal = 8.dp),
                color = Color.Gray,
                style = MaterialTheme.typography.bodySmall,
            )
            Text(if (expired) "era $percent" else percent, fontWeight = FontWeight.SemiBold)
        }
        val color = when {
            window.usedPercent >= 95 -> Red
            window.usedPercent >= 80 -> Yellow
            else -> Green
        }
        LinearProgressIndicator(
            progress = { if (expired) 0f else (window.usedPercent / 100).toFloat() },
            modifier = Modifier.fillMaxWidth().padding(top = 3.dp),
            color = color,
            drawStopIndicator = {},
        )
    }
}

private fun span(duration: Duration): String {
    val minutes = duration.toMinutes().coerceAtLeast(0)
    return when {
        minutes < 60 -> "$minutes min"
        minutes < 1440 -> "${minutes / 60} h ${minutes % 60} min"
        else -> "${minutes / 1440} d ${minutes % 1440 / 60} h"
    }
}
