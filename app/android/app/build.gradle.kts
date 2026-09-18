import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Play upload key. key.properties and the keystore it names (written together
// by tools/make-android-key.sh) both live under ~/keys/spacesyntaxapp — NEVER
// inside the repo, even gitignored: this project lives in a Dropbox-synced
// folder, and a gitignored file inside it still syncs to every machine on the
// account. (It did: key.properties sat in app/android/ until 2026-09-18,
// syncing its plaintext store/key password everywhere.) When the properties
// file is absent, or present but the keystore path it names does not resolve
// on THIS machine (a synced copy from another machine, say), the release
// build falls back to debug signing so it still builds — loudly, so a
// half-working signing setup is never mistaken for a working one. That
// artefact is installable by hand but Play will refuse it, which is the
// correct way round.
val keystoreProperties = Properties()
val keystorePropertiesFile = File(System.getProperty("user.home"), "keys/spacesyntaxapp/key.properties")
val hasUploadKey = if (!keystorePropertiesFile.exists()) {
    false
} else {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    val keystoreFile = file(keystoreProperties["storeFile"] as String)
    if (!keystoreFile.exists()) {
        logger.warn(
            "WARNING: ${keystorePropertiesFile} names a keystore at " +
            "${keystoreFile} that does not exist on this machine — falling " +
            "back to DEBUG signing. This release build will not be " +
            "installable from Play."
        )
        false
    } else {
        true
    }
}

android {
    namespace = "dev.leandrop0x.foreground"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.leandrop0x.foreground"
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
    }

    signingConfigs {
        if (hasUploadKey) {
            create("upload") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasUploadKey) {
                signingConfigs.getByName("upload")
            } else {
                signingConfigs.getByName("debug")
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
