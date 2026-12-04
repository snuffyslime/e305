import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties().apply {
    val candidates = listOf(
        rootProject.file("key.properties"),
        File(System.getProperty("user.home"), ".config/e305.properties"),
    )
    candidates.firstOrNull { it.exists() }?.let { file ->
        FileInputStream(file).use { load(it) }
    }
}

val releaseKeystorePath =
    keystoreProperties.getProperty("storeFile")?.takeIf { it.isNotBlank() }
        ?: System.getenv("E305_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val releaseKeystorePassword =
    keystoreProperties.getProperty("storePassword")?.takeIf { it.isNotBlank() }
        ?: System.getenv("E305_KEYSTORE_PASSWORD")?.takeIf { it.isNotBlank() }
val releaseKeyAlias =
    keystoreProperties.getProperty("keyAlias")?.takeIf { it.isNotBlank() }
        ?: System.getenv("E305_KEY_ALIAS")?.takeIf { it.isNotBlank() }
val releaseKeyPassword =
    keystoreProperties.getProperty("keyPassword")?.takeIf { it.isNotBlank() }
        ?: System.getenv("E305_KEY_PASSWORD")?.takeIf { it.isNotBlank() }

val hasReleaseKeystore =
    releaseKeystorePath != null &&
        releaseKeystorePassword != null &&
        releaseKeyAlias != null &&
        releaseKeyPassword != null

android {
    namespace = "org.snuffyslime.e305"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "org.snuffyslime.e305"
        // Minimum Android 8.0 (API 26) for adaptive icons, notification channels,
        // Android Keystore modern ciphers, and ML Kit GenAI Prompt API.
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                val resolvedPath = if (releaseKeystorePath!!.startsWith("~/")) {
                    File(System.getProperty("user.home"), releaseKeystorePath.removePrefix("~/")).path
                } else {
                    releaseKeystorePath
                }
                storeFile = rootProject.file(resolvedPath)
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    val isBundleTask = gradle.startParameter.taskNames.any {
        it.contains("bundle", ignoreCase = true)
    }
    val compressJniLibs = (findProperty("e305.compressJniLibs") as? String)
        ?.toBooleanStrictOrNull()
        ?: !isBundleTask

    packaging {
        jniLibs {
            // Compress native .so libraries for direct APKs to cut download size
            // by ~36 MB, while keeping Play Store .aab bundles uncompressed so
            // Play handles wire compression without double-extracting on disk.
            useLegacyPackaging = compressJniLibs
        }
    }

    testOptions {
        unitTests.all { test ->
            System.getenv("TMPDIR")?.takeIf { it.isNotBlank() }?.let { tmp ->
                test.systemProperty("java.io.tmpdir", tmp)
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.work:work-runtime-ktx:2.10.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    implementation("com.google.mlkit:genai-prompt:1.0.0-beta5")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.32.0")
    testImplementation("junit:junit:4.13.2")
}
