import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Explicit opt-in used only by the dedicated staging APK workflow.
val deepctStaging = providers.gradleProperty("deepctStaging").orNull.let { value ->
    require(value == null || value == "true" || value == "false") { "Invalid deepctStaging property" }
    value == "true"
}

// The permanent release key. Android only installs an update over an app signed
// with the same key, and the debug key differs on every build machine. The file
// is never committed: GitHub Actions writes it from the repository secrets.
val releaseKey = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

android {
    namespace = "id.go.brin.neutronct"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Reverse-DNS of the institution that owns the app. Changing this
        // after a release installs a second copy alongside the first rather
        // than updating it, so it had to be settled before distribution.
        applicationId = if (deepctStaging) "id.go.brin.neutronct.staging" else "id.go.brin.neutronct"
        manifestPlaceholders["deepctAppLabel"] = if (deepctStaging) "deepCT-AI Staging" else "deepCT-AI"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (!releaseKey.isEmpty) {
            create("release") {
                storeFile = rootProject.file(releaseKey.getProperty("storeFile"))
                storePassword = releaseKey.getProperty("storePassword")
                keyAlias = releaseKey.getProperty("keyAlias")
                keyPassword = releaseKey.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Without the key, `flutter run --release` still works on any machine.
            signingConfig = signingConfigs.getByName(if (releaseKey.isEmpty) "debug" else "release")
        }
    }
}

// The release APK leaves this machine under the product's name, not Gradle's.
//
// It cannot be done with `outputFileName`. Flutter's own Gradle plugin copies
// the APK into `build/app/outputs/flutter-apk/` and renames it to
// `app-<build-mode>.apk` on the way — that name is built from the variant, not
// read from the output, so setting `outputFileName` only renames the earlier
// copy under `outputs/apk/release/`.
//
// Renaming the file instead of copying it is not an option either: after Gradle
// returns, `flutter build apk` looks for `app-release.apk` by that exact name
// and exits with "Gradle build failed to produce an .apk file" if it is gone.
// So the copy stays and the named one sits beside it.
//
// `finalizedBy` rather than `doLast`: the plugin adds its copy as a `doLast` on
// assembleRelease during `afterEvaluate`, and an action registered here could
// land ahead of it and run before the file exists.
val renameReleaseApk by tasks.registering {
    description = "Copies the release APK to a versioned filename without overwriting previous releases."
    doLast {
        val outputs = layout.buildDirectory.dir("outputs/flutter-apk").get().asFile
        val built = File(outputs, "app-release.apk")
        val versionName = android.defaultConfig.versionName ?: "1.0.0"
        val versionedFile = File(outputs, "deepct-ai-v$versionName.apk")
        if (built.exists()) {
            built.copyTo(versionedFile, overwrite = true)
            logger.lifecycle("Copied versioned release APK to ${versionedFile.absolutePath}")
        } else {
            logger.warn("No app-release.apk in $outputs — nothing renamed.")
        }
    }
}

tasks.matching { it.name == "assembleRelease" }.configureEach {
    finalizedBy(renameReleaseApk)
}

dependencies {
    // FileProvider, for handing the downloaded update to Android's installer.
    implementation("androidx.core:core:1.13.1")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
