import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// Analysis, history and sharing logic. No Android here, so it tests without a phone.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
        allWarningsAsErrors = true
    }
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

// Made-up runs, and what the iPhone app says about them.
val samples = rootProject.file("../../testdata")

tasks.test {
    useJUnitPlatform()
    inputs.dir(samples)
    systemProperty("runner.samples", samples.absolutePath)
}

dependencies {
    api(libs.coroutines.core)
    implementation(libs.serialization.json)
    testImplementation(libs.kotlin.test)
    testImplementation(libs.coroutines.test)
}
