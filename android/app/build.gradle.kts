plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.meowmsg.app"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.meowmsg.app"
        minSdk = 24
        targetSdk = 34
        versionCode = 10
        versionName = "2.0.3-android-rust"

        ndk {
            abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        }
    }

    signingConfigs {
        create("release") {
            val ksPath = System.getenv("MEOWMSG_KEYSTORE_PATH")
            val ksPass = System.getenv("MEOWMSG_KEYSTORE_PASS")
            val ksAlias = System.getenv("MEOWMSG_KEY_ALIAS")
            val keyPass = System.getenv("MEOWMSG_KEY_PASS")
            if (!ksPath.isNullOrBlank() && file(ksPath).exists() && !ksPass.isNullOrBlank() && !ksAlias.isNullOrBlank()) {
                storeFile = file(ksPath)
                storePassword = ksPass
                keyAlias = ksAlias
                keyPassword = if (!keyPass.isNullOrBlank()) keyPass else ksPass
            }
            enableV1Signing = true
            enableV2Signing = true
            enableV3Signing = true
            enableV4Signing = false
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            val rel = signingConfigs.getByName("release")
            signingConfig = if (rel.storeFile != null) rel else signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    // Lightweight native shell using Android framework + Rust JNI core for Android 7.0 (API 24)+
}
