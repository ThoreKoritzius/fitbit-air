pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
}
val pomOnly = providers.gradleProperty("pomOnly").isPresent
dependencyResolutionManagement {
    repositories {
        exclusiveContent {
            forRepository {
                maven {
                    url = uri("../build/repository")
                    if (pomOnly) {
                        metadataSources {
                            mavenPom()
                            ignoreGradleMetadataRedirection()
                        }
                    }
                }
            }
            filter { includeGroup("io.github.thorekoritzius") }
        }
        google()
        mavenCentral()
    }
}
rootProject.name = "fitbit-air-native-consumer"
