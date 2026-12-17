plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "de.appcreation.mobileslicer"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "de.appcreation.mobileslicer"
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        val builtAbis = file("src/main/jniLibs")
            .listFiles()
            ?.filter { it.isDirectory && file("${it.path}/libplate_bambu.so").exists() }
            ?.map { it.name }
            .orEmpty()
        if (builtAbis.isNotEmpty()) {
            ndk {
                abiFilters += builtAbis
            }
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = false
        }
    }

    buildTypes {
        release {
            // The release key stays outside Gradle. Verify the signed package
            // with scripts/verify_android_release.py before distribution.
            signingConfig = null
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.webkit:webkit:1.14.0")
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
