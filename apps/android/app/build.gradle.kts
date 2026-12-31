plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
}

// The android-release workflow gives the upload key. Without it a release is unsigned,
// so anyone can build one, but with only a part of it the build stops.
val signingNames = listOf("ANDROID_KEYSTORE_PATH", "ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD")
val signing = signingNames.mapNotNull { providers.environmentVariable(it).orNull?.takeIf(String::isNotBlank) }
if (signing.isNotEmpty() && signing.size != signingNames.size) {
    throw GradleException("Set all of $signingNames, or none for an unsigned build")
}

android {
    namespace = "com.ensignenterprises.runner"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "com.ensignenterprises.runner"
        // Android 10 is the first with a location type for services. It covers about 97% of phones.
        minSdk = 29
        targetSdk = 37
        versionCode = providers.environmentVariable("ANDROID_VERSION_CODE").orNull?.toInt() ?: 1
        versionName = "0.1.0"
        // What tools/build-tunnel.sh makes. Without its part, a phone would crash.
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
    }

    if (signing.isNotEmpty()) {
        signingConfigs.create("upload") {
            storeFile = file(signing[0])
            storePassword = signing[1]
            keyAlias = signing[2]
            keyPassword = signing[3]
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
        // For testing on a phone without the upload key. It installs beside the
        // real app, so neither ever has to be removed together with its runs.
        create("preview") {
            initWith(getByName("release"))
            applicationIdSuffix = ".preview"
            versionNameSuffix = "-preview"
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += "release"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        compose = true
    }

    lint {
        warningsAsErrors = true
        // These change without a commit, so they would break old builds.
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion", "OldTargetApi")
    }
}

kotlin {
    compilerOptions {
        allWarningsAsErrors = true
    }
}

// The way to groups, from server/phone. It needs Go, and the NDK in the Android SDK.
val repository = rootProject.file("../..")
val tunnelLibrary = layout.buildDirectory.file("tunnel/tunnel.aar")
val buildTunnel = tasks.register<Exec>("buildTunnel") {
    description = "Makes the library for reaching a group"
    inputs.files(
        fileTree(repository.resolve("server/phone")) { include("*.go") }, repository.resolve("server/go.mod"),
        repository.resolve("server/go.sum"), repository.resolve("tools/build-tunnel.sh"),
    )
    outputs.file(tunnelLibrary)
    workingDir = repository
    val sdk = androidComponents.sdkComponents.sdkDirectory
    doFirst { environment("ANDROID_HOME", sdk.get().asFile.absolutePath) }
    // Newer phones have pages of 16 KB. An NDK before 28 makes a library for them only when told.
    environment("CGO_LDFLAGS", "-Wl,-z,max-page-size=16384")
    commandLine("bash", "tools/build-tunnel.sh", tunnelLibrary.get().asFile.absolutePath)
}

// CI builds a release that nobody gets, and allows it with -PallowPlaceholderPages.
val checkPages = tasks.register("checkPages") {
    description = "Stops a release without a privacy policy and terms"
    val pages = layout.projectDirectory.file("src/main/kotlin/com/ensignenterprises/runner/welcome/Legal.kt").asFile
    val isAllowed = providers.gradleProperty("allowPlaceholderPages").isPresent
    inputs.file(pages)
    doLast {
        if (!isAllowed && ".invalid/" in pages.readText()) {
            throw GradleException("Legal.kt still has a placeholder instead of the privacy policy or the terms")
        }
    }
}
tasks.matching { it.name == "preReleaseBuild" }.configureEach { dependsOn(checkPages) }

dependencies {
    implementation(project(":core"))
    implementation(files(tunnelLibrary).builtBy(buildTunnel))
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.material3)
    implementation(libs.activity.compose)
    implementation(libs.core.ktx)
    implementation(libs.core.altitude)
    implementation(libs.coroutines.android)
    implementation(libs.lifecycle.compose)
    implementation(libs.navigation.compose)
    implementation(libs.maplibre)
}
