plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.martin27222.simpleshare"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.martin27222.simpleshare"
        // PLAN D35: Android 12.
        minSdk = 31
        // WHY fest 36 statt „neueste": ab 37 verlangt Android für das lokale Netz eine
        // Laufzeit-Berechtigung (PLAN R8) – erst anheben, wenn die App danach fragt.
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // WHY aus der Umgebung: der Schlüssel liegt nie im Repo, nur als Secret in GitHub Actions
    // (`.github/workflows/android.yml`).  Ohne ihn (lokal, PRs) signiert der Debug-Schlüssel.
    val releaseKeystore: String? = System.getenv("ANDROID_KEYSTORE_FILE")
    signingConfigs {
        if (releaseKeystore != null) {
            create("release") {
                val password: String = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                    ?: error("ANDROID_KEYSTORE_PASSWORD fehlt")
                storeFile = file(releaseKeystore)
                storeType = "PKCS12"
                storePassword = password
                keyAlias = "simpleshare"
                keyPassword = password
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                signingConfigs.getByName(if (releaseKeystore != null) "release" else "debug")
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
