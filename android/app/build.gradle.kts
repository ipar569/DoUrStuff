import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: android/key.properties, ignored by Git, names the keystore
// and its passwords (docs/runbooks/releases.md). Without it a release build is
// an unsigned review file, and one that asks for signing fails. There is no
// debug-key fallback.
val signingFile = rootProject.file("key.properties")
val signing = Properties().apply {
    if (signingFile.exists()) signingFile.reader().use { load(it) }
}
if (signingFile.exists()) {
    val missing = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
        .filter { signing.getProperty(it).isNullOrBlank() }
    if (missing.isNotEmpty()) {
        throw GradleException("android/key.properties lacks ${missing.joinToString()}")
    }
    if (!file(signing.getProperty("storeFile")).exists()) {
        throw GradleException("The keystore named in android/key.properties does not exist")
    }
} else if (System.getenv("DOURSTUFF_REQUIRE_SIGNING") == "true") {
    throw GradleException("A signed build needs android/key.properties")
}

// The app is only in the APK for the platforms it is built for, while a plugin
// can bring its library for others. Android would install the APK there too,
// and it would crash at start, so the other libraries are left out. A build
// split per ABI already does this, and Android refuses both settings together.
val splitPerAbi = (findProperty("split-per-abi") as String?).toBoolean()
val builtAbis = (findProperty("target-platform") as String?)?.split(",")?.map {
    when (it) {
        "android-arm" -> "armeabi-v7a"
        "android-arm64" -> "arm64-v8a"
        "android-x64" -> "x86_64"
        else -> throw GradleException("Unknown target platform $it")
    }
}

android {
    namespace = "app.dourstuff.dourstuff"
    // flutter_local_notifications needs compileSdk 37 or later.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Scheduled notifications rely on desugared java.time APIs.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Stable application identity; changing it creates a separate install.
        applicationId = "app.dourstuff.dourstuff"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // The scheme the browser returns to after sign-in; see SignInBuild in
        // lib/app/account_sign_in.dart.
        manifestPlaceholders["signInScheme"] = "app.dourstuff.dourstuff"
        // Flutter has set all its platforms here by now.
        if (builtAbis != null && !splitPerAbi) {
            ndk {
                abiFilters.clear()
                abiFilters.addAll(builtAbis)
            }
        }
    }

    signingConfigs {
        if (signingFile.exists()) {
            create("release") {
                storeFile = file(signing.getProperty("storeFile"))
                storePassword = signing.getProperty("storePassword")
                keyAlias = signing.getProperty("keyAlias")
                keyPassword = signing.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            manifestPlaceholders["signInScheme"] = "app.dourstuff.probe"
        }
        release {
            // Null without credentials: unsigned.
            signingConfig = signingConfigs.findByName("release")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
