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
        versionCode = 1
        versionName = "1.0.0-android5-lite"
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            signingConfig = signingConfigs.getByName("debug")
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
