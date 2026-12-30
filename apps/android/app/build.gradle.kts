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
            ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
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

dependencies {
    implementation(project(":core"))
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
