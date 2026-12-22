package com.thiagoperea.quotadeck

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

fun providerName(id: String) = when (id) {
    "opencode" -> "OpenCode"
    "antigravity" -> "Antigravity"
    "codex" -> "Codex"
    "claude" -> "Claude"
    else -> id
}
