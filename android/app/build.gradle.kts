import java.net.URI
import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.cert.X509Certificate
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val profile = providers.environmentVariable("RP_ANDROID_PROFILE").orNull
val releaseRequested = gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) }
val signedRelease = profile == "store" || profile == "rehearsal"
fun requiredSetting(name: String): String =
    providers.environmentVariable(name).orNull?.takeIf { it.isNotBlank() }
        ?: throw GradleException("RetailPulse release requires $name.")

fun releaseOrigin(): String {
    val approved = requiredSetting("RP_ANDROID_API_ORIGIN")
    val uri = runCatching { URI(approved) }.getOrNull()
    val host = uri?.host
    val dnsLabel = "[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?"
    val publicDns = Regex("(?:$dnsLabel\\.)+[a-z][a-z0-9-]{1,62}")
    val reserved = setOf("test", "invalid", "example", "localhost", "local", "internal", "onion")
    val valid = when (profile) {
        "rehearsal" -> uri != null && host == "localhost" && uri.port in 1024..65535 &&
            approved == "https://localhost:${uri.port}"
        else -> host != null && host.length <= 253 && publicDns.matches(host) &&
            host.substringAfterLast('.') !in reserved && approved == "https://$host"
    }
    if (!valid) throw GradleException("RetailPulse release requires a canonical HTTPS origin for its profile.")
    return approved
}

if (releaseRequested && profile !in setOf("preview", "rehearsal", "store")) {
    throw GradleException("Set RP_ANDROID_PROFILE to preview, rehearsal, or store for an Android release.")
}
val releasePackage = if (signedRelease) requiredSetting("RP_ANDROID_APP_ID") else null
if (signedRelease) {
    val validPackage = releasePackage != null && Regex("[a-z][a-z0-9_]*(?:\\.[a-z][a-z0-9_]*)+")
        .matches(releasePackage)
    val disposable = "com.gopichandretailapps.retailpulse.rehearsal"
    if (!validPackage || (profile == "rehearsal" && releasePackage != disposable) ||
        (profile == "store" && releasePackage!!.split('.').any { it in setOf("dev", "it", "rehearsal", "preview") })
    ) throw GradleException("RetailPulse release requires a valid package ID for its profile.")

    val approved = releaseOrigin()
    val defines = runCatching {
        providers.gradleProperty("dart-defines").orNull.orEmpty().split(',').filter { it.isNotEmpty() }
            .map { String(Base64.getDecoder().decode(it), Charsets.UTF_8) }
    }.getOrElse { throw GradleException("RetailPulse could not read the Flutter build defines.") }
    if (defines.filter { it.startsWith("RP_API_BASE=") } != listOf("RP_API_BASE=$approved")) {
        throw GradleException("Pass exactly one RP_API_BASE matching RP_ANDROID_API_ORIGIN.")
    }
    if (profile == "store") {
        val authOrigin = defines.singleOrNull { it.startsWith("RP_AUTH_ORIGIN=") }?.substringAfter('=')
        val authKey = defines.singleOrNull { it.startsWith("RP_AUTH_PUBLISHABLE_KEY=") }?.substringAfter('=')
        val providers = defines.singleOrNull { it.startsWith("RP_AUTH_PROVIDERS=") }
            ?.substringAfter('=')?.split(',').orEmpty()
        val callback = defines.filter { it.startsWith("RP_AUTH_CALLBACK_SCHEME=") }
        if (authOrigin == null || !Regex("https://[a-z0-9]+[.]supabase[.]co").matches(authOrigin) ||
            authKey?.startsWith("sb_publishable_") != true || providers.isEmpty() ||
            providers.toSet().size != providers.size ||
            providers.any { it !in setOf("google", "azure", "apple", "facebook") } ||
            callback != listOf("RP_AUTH_CALLBACK_SCHEME=$releasePackage.auth")
        ) throw GradleException("RetailPulse store requires a canonical issuer, publishable key, enabled providers, and the package callback.")
    }
    val testCertificates = defines.filter { it.startsWith("RP_REHEARSAL_CERT=") }
    if (profile == "store" && testCertificates.isNotEmpty() || testCertificates.size > 1) {
        throw GradleException("The rehearsal certificate is only supported in a rehearsal build.")
    }

    val previous = requiredSetting("RP_ANDROID_PREVIOUS_VERSION_CODE").toIntOrNull()
    if (previous == null || previous < 0 || flutter.versionCode !in 1..2_100_000_000 ||
        flutter.versionCode <= previous
    ) throw GradleException("The Android build number must exceed RP_ANDROID_PREVIOUS_VERSION_CODE.")
}

android {
    namespace = "com.gopichandretailapps.retailpulse"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Development identity for synthetic local builds. The permanent ID, its owner and signing custody
        // must be confirmed before distribution (see docs/RELEASE-EVIDENCE.md).
        applicationId = releasePackage ?: "com.gopichandretailapps.retailpulse.dev"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        if (providers.gradleProperty("target-platform").orNull == "android-arm64" &&
            providers.gradleProperty("split-per-abi").orNull != "true"
        ) {
            // Keep transitive JNI libraries from advertising ABIs without a Flutter app binary.
            ndk.abiFilters.clear()
            ndk.abiFilters.add("arm64-v8a")
        }
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (signedRelease) create("retailPulseRelease") {
            val keyFile = file(requiredSetting("RP_ANDROID_KEYSTORE"))
            val storeSecret = requiredSetting("RP_ANDROID_STORE_PASSWORD")
            val alias = requiredSetting("RP_ANDROID_KEY_ALIAS")
            val keySecret = requiredSetting("RP_ANDROID_KEY_PASSWORD")
            val expected = requiredSetting("RP_ANDROID_SIGNER_SHA256").replace(":", "").lowercase()
            val actual = runCatching {
                val store = KeyStore.getInstance(keyFile, storeSecret.toCharArray())
                val cert = store.getCertificate(alias) as X509Certificate
                require(store.getKey(alias, keySecret.toCharArray()) is PrivateKey)
                require(!cert.subjectX500Principal.name.contains("CN=Android Debug", ignoreCase = true))
                MessageDigest.getInstance("SHA-256").digest(cert.encoded).joinToString("") { "%02x".format(it) }
            }.getOrElse { throw GradleException("RetailPulse could not open the release signing identity.") }
            if (expected != actual) throw GradleException("RetailPulse release signing fingerprint differs.")
            storeFile = keyFile
            storePassword = storeSecret
            keyAlias = alias
            keyPassword = keySecret
        }
    }

    buildTypes {
        release {
            signingConfig = when {
                signedRelease -> signingConfigs.getByName("retailPulseRelease")
                profile == "preview" -> signingConfigs.getByName("debug")
                else -> null
            }
        }
    }
}

tasks.configureEach {
    if (name == "preReleaseBuild") doFirst {
        if (profile !in setOf("preview", "rehearsal", "store")) {
            throw GradleException("RetailPulse Android release requires an explicit profile.")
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
