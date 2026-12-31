import groovy.json.JsonSlurper
import java.security.MessageDigest
import java.util.HexFormat

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val pinnedNdkVersion = "28.2.13676358"
val coreRevision = rootProject.file("../../scripts/core_revision.txt").readText().trim()
check(Regex("[a-f0-9]{40}").matches(coreRevision)) { "Invalid revision in scripts/core_revision.txt" }
val nativeInputs = rootProject.file("../../Build/android-native/$coreRevision")
val jniLibraries = nativeInputs.resolve("jniLibs")
val prepareNative = "Run python3 scripts/prepare_android.py from the repository root."
val builtAbis = listOf("arm64-v8a", "x86_64").filter { abi ->
    val library = jniLibraries.resolve("$abi/libplate_bambu.so")
    val manifest = nativeInputs.resolve("provenance/$abi.json")
    if (!library.exists() && !manifest.exists()) {
        return@filter false
    }
    check(library.isFile && manifest.isFile) { "Incomplete Android engine for $abi. $prepareNative" }
    val metadata = JsonSlurper().parse(manifest) as? Map<*, *>
        ?: error("Invalid Android engine provenance for $abi. $prepareNative")
    check(metadata["core_revision"] == coreRevision &&
        metadata["abi"] == abi &&
        metadata["ndk_version"] == pinnedNdkVersion
    ) { "Unexpected Android engine provenance for $abi. $prepareNative" }
    val digest = MessageDigest.getInstance("SHA-256")
    library.inputStream().buffered().use { stream ->
        val buffer = ByteArray(64 * 1024)
        var size = stream.read(buffer)
        while (size != -1) {
            digest.update(buffer, 0, size)
            size = stream.read(buffer)
        }
    }
    check(metadata["sha256"] == HexFormat.of().formatHex(digest.digest())) {
        "Android engine checksum mismatch for $abi. $prepareNative"
    }
    true
}

android {
    namespace = "de.appcreation.mobileslicer"
    compileSdk = 36
    ndkVersion = pinnedNdkVersion

    sourceSets.getByName("main").jniLibs.setSrcDirs(listOf(jniLibraries))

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

        ndk {
            abiFilters += builtAbis
        }
        externalNativeBuild {
            cmake {
                arguments += "-DANDROID_STL=c++_static"
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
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

tasks.named("preBuild") {
    doFirst {
        check(builtAbis.isNotEmpty()) { "No Android engine prepared for Core $coreRevision. $prepareNative" }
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
