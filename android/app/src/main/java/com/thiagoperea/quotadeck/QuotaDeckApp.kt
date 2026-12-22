package com.thiagoperea.quotadeck

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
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
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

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

    QuotaDeckTheme {
        val palette = LocalPalette.current
        Surface(Modifier.fillMaxSize(), color = palette.bg) {
            val current = pairing
            val background = Modifier
                .fillMaxSize()
                .background(Brush.verticalGradient(listOf(palette.glow, palette.bg), endY = 1200f))
            Box(background, contentAlignment = Alignment.TopCenter) {
                if (current == null) {
                    PairScreen(scanError ?: error, onScan)
                } else {
                    PullToRefreshBox(
                        isRefreshing = refreshing,
                        onRefresh = ::refresh,
                        modifier = Modifier.safeDrawingPadding().widthIn(max = 600.dp),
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

/** O mesmo ícone do desktop. */
@Composable
private fun Mark(size: Dp) {
    Image(
        painterResource(R.drawable.ic_gauge),
        contentDescription = null,
        modifier = Modifier.size(size),
    )
}

/** Superfície elevada: a base de todos os blocos da tela. */
@Composable
private fun Panel(
    modifier: Modifier = Modifier,
    tint: Color? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val palette = LocalPalette.current
    val shape = RoundedCornerShape(20.dp)
    val top = tint?.copy(alpha = if (palette.dark) 0.13f else 0.09f)?.compositeOver(palette.panel2)
        ?: palette.panel2
    Column(
        modifier
            .shadow(if (palette.dark) 10.dp else 3.dp, shape)
            .background(Brush.verticalGradient(listOf(top, palette.panel), endY = 260f), shape)
            .border(1.dp, tint?.copy(alpha = 0.3f)?.compositeOver(palette.border) ?: palette.border, shape)
            .padding(16.dp),
        content = content,
    )
}

@Composable
private fun Pill(text: String, color: Color) {
    Row(
        Modifier
            .background(color.copy(alpha = 0.12f), CircleShape)
            .border(1.dp, color.copy(alpha = 0.35f), CircleShape)
            .padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(6.dp).background(color, CircleShape))
        Spacer(Modifier.width(6.dp))
        Text(text, color = color, style = MaterialTheme.typography.labelMedium)
    }
}

/** Faixa de aviso: PC parado, sem conexão, erro de leitura. */
@Composable
private fun Notice(text: String, color: Color, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier
            .fillMaxWidth()
            .background(color.copy(alpha = 0.11f), shape)
            .border(1.dp, color.copy(alpha = 0.3f), shape)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier.size(18.dp).background(color, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Text("!", color = LocalPalette.current.bg, style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.Black)
        }
        Spacer(Modifier.width(10.dp))
        Text(text, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun PairScreen(error: String?, onScan: () -> Unit) {
    val palette = LocalPalette.current
    Column(
        Modifier
            .safeDrawingPadding()
            .widthIn(max = 480.dp)
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spacer(Modifier.height(24.dp))
        Mark(88.dp)
        Spacer(Modifier.height(20.dp))
        Text("QuotaDeck", style = MaterialTheme.typography.headlineLarge)
        Text(
            "As quotas de IA do seu computador, no bolso.",
            color = palette.muted,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(28.dp))
        Panel(Modifier.fillMaxWidth()) {
            Step(1, "Abra o QuotaDeck no computador.")
            Step(2, "Entre em Configurações → Ver no celular.")
            Step(3, "Leia o QR code que aparece na tela.")
        }
        Spacer(Modifier.height(20.dp))
        Button(
            onClick = onScan,
            modifier = Modifier.fillMaxWidth().height(54.dp),
            shape = RoundedCornerShape(16.dp),
        ) { Text("Ler QR code", style = MaterialTheme.typography.titleMedium) }
        if (error != null) {
            Spacer(Modifier.height(16.dp))
            Notice(error, palette.red)
        }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun Step(number: Int, text: String) {
    val palette = LocalPalette.current
    Row(Modifier.padding(vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier.size(28.dp).background(palette.green.copy(alpha = 0.14f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Text("$number", color = palette.green, fontWeight = FontWeight.Bold)
        }
        Spacer(Modifier.width(12.dp))
        Text(text, Modifier.weight(1f))
    }
}

@Composable
private fun QuotaList(snapshot: Snapshot?, error: String?, now: Instant, onUnpair: () -> Unit) {
    val palette = LocalPalette.current
    var confirmUnpair by remember { mutableStateOf(false) }
    val sent = snapshot?.let { Duration.between(it.generatedAt, now) }
    val old = sent != null && sent > Duration.ofHours(2)
    val age = snapshot?.let { Duration.between(dataTime(it), now) }
    val outdated = old || snapshot?.providers?.any { it.stale } == true
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Mark(42.dp)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text("QuotaDeck", style = MaterialTheme.typography.titleLarge)
                    val count = snapshot?.providers?.size
                    Text(
                        when (count) {
                            null -> "pareado com o PC"
                            1 -> "1 provedor"
                            else -> "$count provedores"
                        },
                        color = palette.muted,
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
                when {
                    age == null -> Pill("sem leitura", palette.muted)
                    outdated -> Pill("desatualizado", palette.yellow)
                    else -> Pill("há ${span(age)}", palette.green)
                }
            }
        }
        if (old) item { Notice("O PC parou de enviar há ${span(sent!!)}.", palette.yellow) }
        if (error != null) item { Notice(error, palette.red) }
        if (snapshot == null) {
            item { Empty("Nenhuma leitura ainda.", "Deixe o QuotaDeck aberto no computador e puxe a tela para atualizar.") }
        } else {
            if (snapshot.providers.isEmpty()) {
                item { Empty("Nenhum provedor.", "Ative um provedor no QuotaDeck do computador.") }
            }
            item { Highlights(snapshot, now) }
            items(snapshot.providers, key = { it.id }) { ProviderCard(it, now) }
        }
        item {
            val context = LocalContext.current
            val scope = rememberCoroutineScope()
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                OutlinedButton(
                    onClick = {
                        scope.launch {
                            GlanceAppWidgetManager(context)
                                .requestPinGlanceAppWidget(QuotaWidgetReceiver::class.java)
                        }
                    },
                    modifier = Modifier.fillMaxWidth().padding(top = 6.dp).height(50.dp),
                    shape = RoundedCornerShape(16.dp),
                    border = BorderStroke(1.dp, palette.green.copy(alpha = 0.45f)),
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = palette.green),
                ) { Text("Adicionar widget à tela inicial") }
                TextButton(onClick = { confirmUnpair = true }) {
                    Text("Desparear", color = palette.muted)
                }
            }
        }
    }
    if (confirmUnpair) {
        AlertDialog(
            onDismissRequest = { confirmUnpair = false },
            title = { Text("Desparear este celular?") },
            text = { Text("Para ver as quotas de novo será preciso ler o QR code.") },
            confirmButton = {
                TextButton(onClick = { confirmUnpair = false; onUnpair() }) {
                    Text("Desparear", color = palette.red)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmUnpair = false }) { Text("Cancelar") }
            },
        )
    }
}

@Composable
private fun Empty(title: String, hint: String) {
    Panel(Modifier.fillMaxWidth()) {
        Column(
            Modifier.fillMaxWidth().padding(vertical = 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Mark(48.dp)
            Spacer(Modifier.height(14.dp))
            Text(title, style = MaterialTheme.typography.titleMedium)
            Spacer(Modifier.height(4.dp))
            Text(hint, color = LocalPalette.current.muted, textAlign = TextAlign.Center)
        }
    }
}

/** Os dois números que importam de relance: a menor folga e o próximo reset. */
@Composable
private fun Highlights(snapshot: Snapshot, now: Instant) {
    val palette = LocalPalette.current
    val tightest = summarize(snapshot, now)
        .mapNotNull { summary -> summary.window?.let { summary.id to it } }
        .maxByOrNull { it.second.usedPercent }
    val next = snapshot.providers
        .flatMap { provider -> provider.windows.map { provider.id to it } }
        .filter { (_, window) -> window.resetsAt?.let { it > now } == true }
        .minByOrNull { it.second.resetsAt!! }
    if (tightest == null && next == null) return
    Row(
        Modifier.fillMaxWidth().height(IntrinsicSize.Max),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (tightest != null) {
            val (id, window) = tightest
            val color = palette.usage(window.usedPercent)
            Highlight("MENOR FOLGA", remaining(window.usedPercent, 1), color, providerName(id), "${window.label} · restantes")
        }
        if (next != null) {
            val (id, window) = next
            val reset = window.resetsAt!!
            Highlight(
                "PRÓXIMO RESET",
                span(Duration.between(now, reset)),
                palette.text,
                providerName(id),
                "${window.label} · ${clock(reset, now)}",
            )
        }
    }
}

@Composable
private fun RowScope.Highlight(title: String, value: String, color: Color, first: String, second: String) {
    val muted = LocalPalette.current.muted
    Panel(Modifier.weight(1f).fillMaxHeight(), tint = color.takeIf { it != LocalPalette.current.text }) {
        Text(title, color = muted, style = MaterialTheme.typography.labelSmall)
        Spacer(Modifier.height(4.dp))
        Text(
            value,
            color = color,
            maxLines = 1,
            autoSize = TextAutoSize.StepBased(minFontSize = 18.sp, maxFontSize = 32.sp),
            style = MaterialTheme.typography.headlineLarge.tabular(),
        )
        Spacer(Modifier.height(4.dp))
        Text(first, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
        Text(second, color = muted, style = MaterialTheme.typography.bodySmall)
    }
}

@Composable
private fun ProviderCard(provider: Provider, now: Instant) {
    val palette = LocalPalette.current
    val name = providerName(provider.id)
    val note = provider.errorCode?.let(::errorText)
        ?: "Dado desatualizado.".takeIf { provider.stale }
    Panel(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Logo(provider.id)
            Spacer(Modifier.width(12.dp))
            Text(name, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            val status = status(provider, now)
            Pill(
                status.label,
                when (status) {
                    Status.OK -> palette.green
                    Status.WARNING, Status.LOGIN -> palette.yellow
                    Status.NONE -> palette.muted
                    else -> palette.red
                },
            )
        }
        if (note != null) Notice(note, palette.yellow, Modifier.padding(top = 12.dp))
        var group: String? = null
        for (window in provider.windows.sortedByGroup()) {
            if (window.group != null && window.group != group) {
                Text(
                    window.group.uppercase(),
                    Modifier.padding(top = 18.dp),
                    color = palette.muted,
                    style = MaterialTheme.typography.labelSmall,
                )
            }
            group = window.group
            WindowRow(window, now)
        }
    }
}

private val Brazil = Locale.forLanguageTag("pt-BR")

private fun errorText(code: String) = when (code) {
    "AUTH_MISSING" -> "Sem login no computador."
    "AUTH_EXPIRED" -> "Login expirado no computador."
    "PERMISSION_DENIED", "CREDENTIAL_UNREADABLE" -> "O PC não conseguiu ler a credencial."
    "NETWORK" -> "O PC não conseguiu falar com o provedor."
    "RATE_LIMITED" -> "Muitas consultas; o PC vai tentar mais tarde."
    "PROVIDER_NOT_RUNNING" -> "Aplicativo fechado no computador."
    else -> "O PC não conseguiu ler este provedor."
}

/** O logo que o desktop usa para o provedor. */
@Composable
private fun Logo(id: String) {
    val drawable = when (id) {
        "claude" -> R.drawable.logo_claude
        "codex" -> R.drawable.logo_codex
        "opencode" -> R.drawable.logo_opencode
        "antigravity" -> R.drawable.logo_antigravity
        else -> return
    }
    val palette = LocalPalette.current
    Image(
        painterResource(drawable),
        contentDescription = null,
        modifier = Modifier.size(28.dp),
        // O logo do Codex é quase branco: some no tema claro.
        colorFilter = ColorFilter.tint(palette.text).takeIf { id == "codex" && !palette.dark },
    )
}

/** O PC manda por duração; aqui só junta as janelas do mesmo grupo. */
private fun List<Window>.sortedByGroup() = groupBy { it.group }.values.flatten()

private fun percent(value: Double) = NumberFormat.getNumberInstance(Brazil)
    .apply { maximumFractionDigits = 1 }
    .format(value) + "%"

/** "hoje 18:03", "amanhã 10:44" ou "14/12 08:53", como no desktop. */
private fun clock(instant: Instant, now: Instant): String {
    val zone = ZoneId.systemDefault()
    val time = instant.atZone(zone)
    val hour = DateTimeFormatter.ofPattern("HH:mm").format(time)
    return when (ChronoUnit.DAYS.between(now.atZone(zone).toLocalDate(), time.toLocalDate())) {
        0L -> "hoje $hour"
        1L -> "amanhã $hour"
        else -> "${DateTimeFormatter.ofPattern("dd/MM").format(time)} $hour"
    }
}

@Composable
private fun WindowRow(window: Window, now: Instant) {
    val palette = LocalPalette.current
    val reset = window.resetsAt
    val expired = reset != null && reset <= now
    val color = if (expired) palette.muted else palette.usage(window.usedPercent)
    Column(Modifier.padding(top = 14.dp)) {
        Row(Modifier.fillMaxWidth()) {
            Text(
                window.label,
                Modifier.weight(1f).alignByBaseline(),
                style = MaterialTheme.typography.bodyLarge,
            )
            Text(
                (if (expired) "era " else "") + remaining(window.usedPercent, 1),
                Modifier.alignByBaseline(),
                color = color,
                style = MaterialTheme.typography.headlineSmall.tabular(),
            )
            Text(
                " restantes",
                Modifier.alignByBaseline(),
                color = palette.muted,
                style = MaterialTheme.typography.bodySmall,
            )
        }
        Bar(if (expired) 0f else (window.usedPercent / 100).toFloat(), color)
        Text(
            when {
                expired -> "já passou do reset"
                reset == null -> "${percent(window.usedPercent)} usado"
                else -> "${percent(window.usedPercent)} usado · renova em " +
                    "${span(Duration.between(now, reset))} · ${clock(reset, now)}"
            },
            color = palette.muted,
            style = MaterialTheme.typography.bodySmall.tabular(),
        )
    }
}

/** Barra com as marcas de atenção (80%) e crítico (95%) do desktop. */
@Composable
private fun Bar(progress: Float, color: Color) {
    val palette = LocalPalette.current
    Canvas(Modifier.fillMaxWidth().padding(vertical = 6.dp).height(10.dp)) {
        val radius = CornerRadius(size.height / 2)
        drawRoundRect(palette.track, cornerRadius = radius)
        for (mark in listOf(QdPalette.WARNING, QdPalette.CRITICAL)) {
            drawRect(
                palette.muted.copy(alpha = 0.5f),
                topLeft = Offset(size.width * (mark / 100).toFloat(), 0f),
                size = Size(2.dp.toPx(), size.height),
            )
        }
        if (progress > 0f) {
            val width = (size.width * progress).coerceAtLeast(size.height)
            drawRoundRect(
                Brush.horizontalGradient(listOf(color.copy(alpha = 0.6f), color), endX = width),
                size = Size(width, size.height),
                cornerRadius = radius,
            )
        }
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
