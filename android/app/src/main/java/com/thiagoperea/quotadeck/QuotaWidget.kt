package com.thiagoperea.quotadeck

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalSize
import androidx.glance.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.LinearProgressIndicator
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxHeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

class QuotaWidget : GlanceAppWidget() {
    // O desenho muda com o tamanho: blocos quando há altura, lista quando não há.
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val repository = Repository(context)
        val pairing = repository.pairing()
        val snapshot = pairing?.let(repository::cached)
        provideContent { Content(pairing != null, snapshot, Instant.now()) }
    }
}

class QuotaWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = QuotaWidget()
}

private fun color(value: Long) = ColorProvider(Color(value))

// Mesma paleta escura do desktop (app/lib/src/theme.dart).
private val Ink = color(0xFFE8EBF2)
private val Muted = color(0xFFA8B2C4)
private val Dim = color(0xFF98A1B3)
private val Track = color(0xFF3A4252)
private val Green = color(0xFF3DDC97)
private val Yellow = color(0xFFF5C451)
private val Red = color(0xFFFF6B6B)

private fun style(color: ColorProvider, size: Int, weight: FontWeight = FontWeight.Normal) =
    TextStyle(color = color, fontSize = size.sp, fontWeight = weight)

/** O que um bloco ou uma linha mostra de um provedor. */
private class Gauge(val name: String, val window: Window?, val stale: Boolean) {
    val used = window?.usedPercent ?: 0.0
    val percent = window?.let { remaining(used, 0) } ?: "—"

    // Leitura velha perde a cor de status: ela já não diz como está agora.
    val color = when {
        window == null || stale -> Dim
        used >= 95 -> Red
        used >= 80 -> Yellow
        else -> Green
    }
    val background = when {
        window == null || stale || used < 80 -> R.drawable.widget_tile
        used < 95 -> R.drawable.widget_tile_warn
        else -> R.drawable.widget_tile_crit
    }
}

@Composable
private fun Content(paired: Boolean, snapshot: Snapshot?, now: Instant) {
    Box(
        GlanceModifier
            .fillMaxSize()
            .background(ImageProvider(R.drawable.widget_bg))
            .cornerRadius(24.dp)
            .clickable(actionStartActivity<MainActivity>()),
    ) {
        if (snapshot == null) {
            Empty(if (paired) "Nenhuma leitura ainda." else "Toque para parear com o PC.")
        } else {
            Reading(snapshot, now)
        }
    }
}

@Composable
private fun Empty(message: String) {
    Column(
        GlanceModifier.fillMaxSize().padding(12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Image(ImageProvider(R.drawable.ic_gauge), null, GlanceModifier.size(36.dp))
        Text("QuotaDeck", GlanceModifier.padding(top = 6.dp), style(Ink, 14, FontWeight.Bold))
        Text(message, style = style(Muted, 12))
    }
}

@Composable
private fun Reading(snapshot: Snapshot, now: Instant) {
    val old = Duration.between(snapshot.generatedAt, now) > Duration.ofHours(2)
    val gauges = summarize(snapshot, now).map { summary ->
        Gauge(
            providerName(summary.id),
            summary.window,
            old || snapshot.providers.first { it.id == summary.id }.stale,
        )
    }
    val size = LocalSize.current
    Column(GlanceModifier.fillMaxSize().padding(10.dp)) {
        Header(if (old) snapshot.generatedAt else dataTime(snapshot), now, old, size.width)
        // Glance aceita até 10 filhos por coluna.
        if (size.height >= 170.dp && size.width >= 250.dp) {
            val rows = gauges.chunked(2).take(if (size.height >= 260.dp) 3 else 2)
            for (row in rows) {
                Row(GlanceModifier.fillMaxWidth().defaultWeight().padding(top = 6.dp)) {
                    row.forEachIndexed { index, gauge ->
                        if (index > 0) Spacer(GlanceModifier.width(6.dp))
                        Tile(gauge, GlanceModifier.defaultWeight().fillMaxHeight())
                    }
                }
            }
        } else {
            val fit = ((size.height - 44.dp).value / 18).toInt().coerceIn(1, 8)
            for (gauge in gauges.take(fit)) {
                Line(gauge, size.width, GlanceModifier.fillMaxWidth().defaultWeight())
            }
        }
    }
}

@Composable
private fun Header(readAt: Instant, now: Instant, old: Boolean, width: Dp) {
    // Hora fixa em vez de "há X": o widget não se redesenha a cada minuto.
    val zone = ZoneId.systemDefault()
    val today = LocalDate.ofInstant(readAt, zone) == LocalDate.ofInstant(now, zone)
    val time = DateTimeFormatter.ofPattern(if (today) "HH:mm" else "dd/MM HH:mm")
        .withZone(zone)
        .format(readAt)
    Row(
        GlanceModifier.fillMaxWidth().padding(horizontal = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Image(ImageProvider(R.drawable.ic_gauge), null, GlanceModifier.size(18.dp))
        Text(
            if (old && width < 250.dp) "" else "QuotaDeck",
            GlanceModifier.defaultWeight().padding(start = 6.dp),
            style(Ink, 13, FontWeight.Bold),
            maxLines = 1,
        )
        if (old) {
            Text(
                "PC parou de enviar · $time",
                GlanceModifier
                    .background(ImageProvider(R.drawable.widget_badge))
                    .padding(horizontal = 8.dp, vertical = 2.dp),
                style(Yellow, 11, FontWeight.Medium),
                maxLines = 1,
            )
        } else {
            Text("resta · $time", style = style(Dim, 11), maxLines = 1)
        }
    }
}

@Composable
private fun Tile(gauge: Gauge, modifier: GlanceModifier) {
    Column(
        modifier
            .background(ImageProvider(gauge.background))
            .cornerRadius(14.dp)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(gauge.name, style = style(Muted, 12, FontWeight.Medium), maxLines = 1)
        Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            Text(
                gauge.percent,
                style = style(if (gauge.color == Green) Ink else gauge.color, 24, FontWeight.Bold),
                maxLines = 1,
            )
            Text(
                gauge.window?.let { short(it.label) } ?: "sem dado",
                GlanceModifier.defaultWeight().padding(start = 4.dp, bottom = 4.dp),
                TextStyle(color = Dim, fontSize = 11.sp, textAlign = TextAlign.End),
                maxLines = 1,
            )
        }
        Bar(gauge, GlanceModifier.fillMaxWidth().height(6.dp))
    }
}

@Composable
private fun Line(gauge: Gauge, width: Dp, modifier: GlanceModifier) {
    Row(modifier.padding(horizontal = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(gauge.name, GlanceModifier.width(78.dp), style(Muted, 12), maxLines = 1)
        Bar(gauge, GlanceModifier.defaultWeight().height(5.dp))
        Text(
            gauge.percent,
            GlanceModifier.width(40.dp),
            TextStyle(
                color = if (gauge.color == Green) Ink else gauge.color,
                fontSize = 13.sp,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.End,
            ),
            maxLines = 1,
        )
        if (width >= 300.dp) {
            Text(
                gauge.window?.let { short(it.label) }.orEmpty(),
                GlanceModifier.width(32.dp),
                TextStyle(color = Dim, fontSize = 11.sp, textAlign = TextAlign.End),
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun Bar(gauge: Gauge, modifier: GlanceModifier) {
    LinearProgressIndicator(
        progress = (gauge.used / 100).toFloat(),
        modifier = modifier.cornerRadius(3.dp),
        color = gauge.color,
        backgroundColor = Track,
    )
}

/** "Semanal (7d)" vira "7d" para caber na linha. */
private fun short(label: String) =
    label.substringAfter('(', "").substringBefore(')').ifEmpty { label.removePrefix("Janela de ").replace(" horas", "h") }
