package com.thiagoperea.quotadeck

import android.content.Context
import androidx.glance.appwidget.updateAll
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.concurrent.TimeUnit

private const val WORK = "refresh"

class RefreshWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val repository = Repository(applicationContext)
        val pairing = repository.pairing() ?: return Result.success()
        // Falha de rede espera o próximo ciclo; o widget redesenha mesmo assim
        // para a idade e os resets vencidos ficarem certos.
        withContext(Dispatchers.IO) { runCatching { repository.refresh(pairing) } }
        QuotaWidget().updateAll(applicationContext)
        return Result.success()
    }

    companion object {
        /** Liga o ciclo de 15 min (mínimo do sistema) só quando há pareamento. */
        fun sync(context: Context, paired: Boolean) {
            val manager = WorkManager.getInstance(context)
            if (!paired) {
                manager.cancelUniqueWork(WORK)
                return
            }
            manager.enqueueUniquePeriodicWork(
                WORK,
                ExistingPeriodicWorkPolicy.KEEP,
                PeriodicWorkRequestBuilder<RefreshWorker>(15, TimeUnit.MINUTES)
                    .setConstraints(Constraints(requiredNetworkType = NetworkType.CONNECTED))
                    .build(),
            )
        }
    }
}
