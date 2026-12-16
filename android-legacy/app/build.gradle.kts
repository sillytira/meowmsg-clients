plugins {
    id("com.android.application")
}

android {
    namespace = "com.meowmsg.lite"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.meowmsg.lite"
        minSdk = 21
        targetSdk = 34
        versionCode = 10
        versionName = "2.0.3-android5-lite"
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

    packaging {
        resources {
            excludes += setOf(
                "META-INF/*.kotlin_module",
                "META-INF/LICENSE*",
                "META-INF/NOTICE*",
                "META-INF/DEPENDENCIES",
                "DebugProbesKt.bin"
            )
        }
    }
}

dependencies {
    // Pure Android framework (API 21+ Lollipop) — zero external libraries for minimal APK size & maximum 60FPS speed.
}
