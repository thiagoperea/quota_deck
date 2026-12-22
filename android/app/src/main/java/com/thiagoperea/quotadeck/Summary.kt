package com.thiagoperea.quotadeck

import java.math.RoundingMode
import java.time.Instant

/** Uma linha do widget: a janela mais apertada de cada provedor. */
data class Summary(val id: String, val window: Window?)

/** Janela com reset vencido não conta: o percentual guardado já não vale. */
fun summarize(snapshot: Snapshot, now: Instant): List<Summary> = snapshot.providers.map { provider ->
    Summary(
        provider.id,
        provider.windows
            .filter { it.resetsAt == null || it.resetsAt > now }
            .maxByOrNull { it.usedPercent },
    )
}

/** Os mesmos estados do selo do desktop (`status_badge.dart`). */
enum class Status(val label: String) {
    OK("ok"),
    WARNING("atenção"),
    CRITICAL("crítico"),
    LIMITED("limite"),
    LOGIN("renovar login"),
    ERROR("erro"),
    NONE("sem dado"),
}

private val loginErrors =
    setOf("AUTH_MISSING", "AUTH_EXPIRED", "CREDENTIAL_UNREADABLE", "PERMISSION_DENIED")

fun status(provider: Provider, now: Instant): Status {
    val code = provider.errorCode
    if (code != null) return if (code in loginErrors) Status.LOGIN else Status.ERROR
    val used = provider.windows
        .filter { it.resetsAt == null || it.resetsAt > now }
        .maxOfOrNull { it.usedPercent }
    return when {
        used == null -> Status.NONE
        used >= 100 -> Status.LIMITED
        used >= QdPalette.CRITICAL -> Status.CRITICAL
        used >= QdPalette.WARNING -> Status.WARNING
        else -> Status.OK
    }
}

/** A leitura mais antiga em exibição; sem ela, a hora do envio. */
fun dataTime(snapshot: Snapshot): Instant = snapshot.providers
    .filter { it.windows.isNotEmpty() }
    .mapNotNull { it.collectedAt }
    .minOrNull() ?: snapshot.generatedAt

/**
 * O que resta, sempre arredondado para baixo: nunca anuncia mais folga do que
 * existe.
 */
fun remaining(used: Double, decimals: Int): String = (100.toBigDecimal() - used.toBigDecimal())
    .setScale(decimals, RoundingMode.DOWN)
    .stripTrailingZeros()
    .toPlainString()
    .replace('.', ',') + "%"

fun providerName(id: String) = when (id) {
    "opencode" -> "OpenCode"
    "antigravity" -> "Antigravity"
    "codex" -> "Codex"
    "claude" -> "Claude"
    else -> id
}
