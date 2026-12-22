package com.thiagoperea.quotadeck

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.codescanner.GmsBarcodeScannerOptions
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning

class MainActivity : ComponentActivity() {
    /** Código recebido e ainda não confirmado pelo usuário. */
    private var pendingCode by mutableStateOf<String?>(null)
    private var scanError by mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        if (savedInstanceState == null) pendingCode = intent?.pairingCode()
        val repository = Repository(applicationContext)
        setContent {
            QuotaDeckApp(
                repository = repository,
                pendingCode = pendingCode,
                scanError = scanError,
                onCodeHandled = { pendingCode = null },
                onScan = ::scan,
            )
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.pairingCode()?.let { pendingCode = it }
    }

    // O toque no widget também chega com um endereço (`glance-action:`).
    private fun Intent.pairingCode() = dataString?.takeIf { data?.scheme == "quotadeck" }

    private fun scan() {
        scanError = null
        val options = GmsBarcodeScannerOptions.Builder()
            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
            .build()
        GmsBarcodeScanning.getClient(this, options).startScan()
            .addOnSuccessListener { pendingCode = it.rawValue }
            .addOnFailureListener { scanError = "Não foi possível abrir o leitor de QR code." }
    }
}
