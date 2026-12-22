pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
dependencyResolutionManagement {
    repositories { google(); mavenCentral() }
}
rootProject.name = "fitbit-air-maven"
include(":core")
project(":core").projectDir = file("../../android/core")
