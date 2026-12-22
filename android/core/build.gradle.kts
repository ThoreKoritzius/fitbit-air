// The Fitbit Air core as a plain Android library, without Flutter.
//
// The Flutter plugin (../build.gradle.kts) compiles these same sources; this
// build proves they need nothing from Flutter, runs their JVM tests, and is
// what an Android app depends on. Built from example/android, which includes
// it as :fitbit_air_core.
plugins {
    id("com.android.library")
}

// Native AGP 8 consumers (or AGP 9 hosts opting out of built-in Kotlin)
// still supply the Android Kotlin plugin from their root build.
if (com.android.Version.ANDROID_GRADLE_PLUGIN_VERSION.substringBefore('.').toInt() < 9 ||
    providers.gradleProperty("android.builtInKotlin").orNull == "false") {
    apply(plugin = "org.jetbrains.kotlin.android")
}

android {
    namespace = "dev.airpulse.fitbit_air.core"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }


    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.useJUnitPlatform()
                it.outputs.upToDateWhen { false }
            }
        }
    }
}

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
    compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
}

dependencies {
    implementation("androidx.annotation:annotation:1.9.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.10.2")
    implementation("io.reactivex.rxjava2:rxjava:2.2.21")
    implementation("io.reactivex.rxjava2:rxandroid:2.1.1")
    implementation("com.jakewharton.timber:timber:4.7.1")
    testImplementation("org.jetbrains.kotlin:kotlin-test")
    testImplementation("org.junit.jupiter:junit-jupiter:5.11.4")
    testRuntimeOnly("org.junit.platform:junit-platform-launcher:1.11.4")
    testImplementation("org.mockito:mockito-core:5.8.0")
    // Read-only checks on a phone with a paired Air (src/androidTest); run by hand.
    androidTestImplementation("androidx.test:runner:1.6.2")
    androidTestImplementation("androidx.test:rules:1.6.1")
    androidTestImplementation("androidx.test.ext:junit:1.2.1")
}
