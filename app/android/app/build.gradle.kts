import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.tikum.tikum"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.tikum.tikum"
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
        // Google Maps key from android/local.properties (gitignored), so no
        // key is committed. Empty: the map stays blank.
        val localProps = Properties()
        val localFile = rootProject.file("local.properties")
        if (localFile.exists()) localFile.inputStream().use { localProps.load(it) }
        manifestPlaceholders["MAPS_API_KEY"] = localProps.getProperty("MAPS_API_KEY", "")
        // Invite links (https://<API host>/s/<id>) open the app. The host is
        // API_URL's, from env.json, which Flutter passes to Gradle as base64
        // dart-defines. Without it (sample mode) the filter matches nothing real.
        val apiUrl = (project.findProperty("dart-defines") as String?)
            ?.split(",")
            ?.map { String(java.util.Base64.getDecoder().decode(it)) }
            ?.firstOrNull { it.startsWith("API_URL=") }
            ?.removePrefix("API_URL=")
        manifestPlaceholders["INVITE_HOST"] =
            apiUrl?.let { java.net.URI(it).host } ?: "tikum.invalid"
    }

    // Shared team key from android/key.properties (gitignored), so every
    // laptop's build has the SHA-1 registered for Google sign-in. Without
    // the file (CI, a fresh clone) builds fall back to the debug key.
    val keyProps = Properties()
    val keyFile = rootProject.file("key.properties")
    if (keyFile.exists()) keyFile.inputStream().use { keyProps.load(it) }
    val shared = if (keyFile.exists()) {
        signingConfigs.create("shared") {
            keyAlias = keyProps.getProperty("keyAlias")
            keyPassword = keyProps.getProperty("keyPassword")
            storeFile = file(keyProps.getProperty("storeFile"))
            storePassword = keyProps.getProperty("storePassword")
        }
    } else {
        signingConfigs.getByName("debug")
    }

    buildTypes {
        debug {
            signingConfig = shared
        }
        release {
            signingConfig = shared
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
