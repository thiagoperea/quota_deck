package com.thiagoperea.quotadeck

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.LinearProgressIndicator
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

class QuotaWidget : GlanceAppWidget() {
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

@Composable
private fun Content(paired: Boolean, snapshot: Snapshot?, now: Instant) {
    val text = color(0xFFE6E8EC)
    val muted = color(0xFF8B93A1)
    Column(
        GlanceModifier
            .fillMaxSize()
            .background(color(0xFF0F1115))
            .cornerRadius(20.dp)
            .padding(12.dp)
            .clickable(actionStartActivity<MainActivity>()),
    ) {
        if (snapshot == null) {
            Text(
                if (paired) "Nenhuma leitura ainda." else "Toque para parear com o PC.",
                style = TextStyle(color = muted, fontSize = 13.sp),
            )
            return@Column
        }
        // Hora fixa em vez de "há X": o widget não se redesenha a cada minuto.
        val time = DateTimeFormatter.ofPattern("HH:mm")
            .withZone(ZoneId.systemDefault())
            .format(snapshot.generatedAt)
        val old = Duration.between(snapshot.generatedAt, now) > Duration.ofHours(2)
        Text(
            if (old) "PC parou de enviar · $time" else "QuotaDeck · $time",
            style = TextStyle(color = if (old) color(0xFFE0A100) else muted, fontSize = 11.sp),
        )
        // Glance aceita até 10 filhos por coluna.
        for (summary in summarize(snapshot, now).take(4)) {
            val window = summary.window
            Column(GlanceModifier.fillMaxWidth().padding(top = 6.dp)) {
                Row(GlanceModifier.fillMaxWidth()) {
                    Text(
                        providerName(summary.id),
                        GlanceModifier.defaultWeight(),
                        style = TextStyle(color = text, fontSize = 13.sp),
                    )
                    Text(
                        window?.let { "${it.usedPercent.toInt()}% · ${short(it.label)}" } ?: "sem dado",
                        style = TextStyle(color = text, fontSize = 13.sp, fontWeight = FontWeight.Medium),
                    )
                }
                val used = window?.usedPercent ?: 0.0
                LinearProgressIndicator(
                    progress = (used / 100).toFloat(),
                    modifier = GlanceModifier.fillMaxWidth().height(4.dp),
                    color = color(if (used >= 95) 0xFFE5484D else if (used >= 80) 0xFFE0A100 else 0xFF3DDC97),
                    backgroundColor = color(0xFF2A2F3A),
                )
            }
        }
    }
}

/** "Semanal (7d)" vira "7d" para caber na linha. */
private fun short(label: String) =
    label.substringAfter('(', "").substringBefore(')').ifEmpty { label.removePrefix("Janela de ").replace(" horas", "h") }
