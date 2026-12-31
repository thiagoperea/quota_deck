plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

// Uma versão só para o projeto: a do desktop (`1.0.0+14` → nome e código).
val appVersion = rootProject.file("../app/pubspec.yaml").readLines()
    .first { it.startsWith("version:") }
    .substringAfter(':').trim().split('+')

// Sem a chave no ambiente, o release sai sem assinatura (PRs e forks).
val keystore = System.getenv("ANDROID_KEYSTORE")?.takeIf { it.isNotBlank() }

android {
    namespace = "com.thiagoperea.quotadeck"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "com.thiagoperea.quotadeck"
        minSdk = 26
        targetSdk = 37
        versionCode = appVersion[1].toInt()
        versionName = appVersion[0]
    }
    signingConfigs {
        if (keystore != null) {
            create("release") {
                storeFile = file(keystore)
                storePassword = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("ANDROID_KEY_ALIAS")
                keyPassword = System.getenv("ANDROID_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
    }
    buildFeatures { compose = true }
}

dependencies {
    val compose = platform("androidx.compose:compose-bom:2026.12.00")
    implementation(compose)
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.13.1")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")
    implementation("androidx.glance:glance-appwidget:1.2.0")
    implementation("androidx.work:work-runtime-ktx:2.12.0")

    testImplementation("junit:junit:4.13.2")
    // O org.json do Android é só um stub nos testes de JVM.
    testImplementation("org.json:json:20261213")
}

tasks.withType<Test>().configureEach {
    // O mesmo vetor que o teste Dart lê.
    systemProperty(
        "remoteVector",
        rootProject.file("../packages/core/test/fixtures/remote-v1.json").absolutePath,
    )
}
