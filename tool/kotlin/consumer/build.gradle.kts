plugins {
    id("com.android.application") version "9.1.0"
}

android {
    namespace = "dev.airpulse.nativecheck"
    compileSdk = 36
    buildFeatures { buildConfig = true }
    defaultConfig {
        minSdk = 24
        targetSdk = 36
        buildConfigField("boolean", "PHONE", providers.gradleProperty("phone").isPresent.toString())
        buildConfigField("boolean", "TAP", providers.gradleProperty("tap").isPresent.toString())
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
        }
    }
}

dependencies {
    // No project dependency, Flutter plugin or extra coroutine dependency.
    implementation("io.github.thorekoritzius:fitbit-air:0.5.0")
}
