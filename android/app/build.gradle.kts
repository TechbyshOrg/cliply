import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")

if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// Internal review build that installs next to the Play Store app and never shares its
// data: flutter build apk --release -P cliplyPreview=true
val isPreview = providers.gradleProperty("cliplyPreview").orNull == "true"

android {
    namespace = "com.techbysh.cliply"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = "com.techbysh.cliply"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion

        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "Cliply"

        if (isPreview) {
            applicationIdSuffix = ".preview"
            // The version under development. The released version stays in pubspec.yaml.
            versionCode = 7
            versionName = "1.4.0"
            versionNameSuffix = "-preview"
            manifestPlaceholders["appLabel"] = "Cliply Preview"
        }
    }

    signingConfigs {
        create("release") {

            val storeFilePath = keystoreProperties["storeFile"] as String?

            if (storeFilePath != null) {
                storeFile = file(storeFilePath)
            }

            storePassword = keystoreProperties["storePassword"] as String?
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
        }
    }

    buildTypes {
        getByName("release") {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )

            if (isPreview) {
                signingConfig = signingConfigs.getByName("debug")
            } else if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    // Parts of Bouncy Castle that its Argon2id code never reads.
    packaging.resources.excludes += setOf(
        "META-INF/versions/*/OSGI-INF/MANIFEST.MF",
        "META-INF/services/java.security.Provider",
        "org/bouncycastle/**.properties",
    )
}

// Device tests uninstall the app they test, so they only exist for the preview build.
androidComponents {
    beforeVariants { it.enableAndroidTest = isPreview }
}

dependencies {
    // Argon2id for Private Vault. Called directly, never registered as a security provider.
    implementation("org.bouncycastle:bcprov-jdk18on:1.87")
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
