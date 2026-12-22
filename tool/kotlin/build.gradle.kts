import com.android.build.api.dsl.LibraryExtension
import org.jetbrains.dokka.gradle.DokkaExtension
import org.jetbrains.dokka.gradle.tasks.DokkaGeneratePublicationTask

plugins {
    id("com.android.library") version "9.1.0" apply false
    id("org.jetbrains.dokka") version "2.3.1" apply false
}

val repo = rootDir.resolve("../..")
val staging = layout.buildDirectory.dir("repository")

// Isolate publishing plugins from Flutter builds and source-module consumers.
project(":core") {
    apply(plugin = "com.android.library")
    apply(plugin = "org.jetbrains.dokka")
    apply(plugin = "maven-publish")
    group = "io.github.thorekoritzius"
    version = "0.5.0"
    layout.buildDirectory.set(rootProject.layout.buildDirectory.dir("core"))

    val notices = tasks.register<Sync>("prepareNotices") {
        from(repo) {
            include("LICENSE", "LICENSE-APACHE-2.0", "THIRD_PARTY_NOTICES.md",
                "third_party/golden-gate/NOTICE", "third_party/mbedtls/LICENSE",
                "third_party/lwip/COPYING")
        }
        into(layout.buildDirectory.dir("generated/assets/fitbit-air"))
    }
    tasks.named("preBuild") { dependsOn(notices) }
    extensions.configure<LibraryExtension> {
        sourceSets.getByName("main").assets.directories.add(layout.buildDirectory.dir("generated/assets").get().asFile.path)
        publishing.singleVariant("release") { withSourcesJar() }
    }

    extensions.configure<DokkaExtension> {
        moduleName.set("Fitbit Air")
        dokkaPublications.configureEach { offlineMode.set(true) }
        dokkaSourceSets.maybeCreate("main").apply {
            sourceRoots.from(file("src/main/kotlin"))
            classpath.from(provider { configurations.getByName("releaseCompileClasspath") })
            jdkVersion.set(17)
        }
        dokkaSourceSets.configureEach {
            suppress.set(!name.contains("main", ignoreCase = true))
            perPackageOption {
                matchingRegex.set("com[.]fitbit[.].*")
                suppress.set(true)
            }
        }
    }
    val docs = tasks.register<Jar>("apiDocsJar") {
        archiveClassifier.set("javadoc")
        from(tasks.named<DokkaGeneratePublicationTask>("dokkaGeneratePublicationHtml").flatMap { it.outputDirectory })
    }

    extensions.configure<PublishingExtension> {
        repositories.maven {
            name = "staging"
            url = staging.get().asFile.toURI()
        }
        publications.register<MavenPublication>("sdk") {
            artifactId = "fitbit-air"
            afterEvaluate { from(components["release"]) }
            artifact(docs)
            pom {
                name.set("Fitbit Air for Android")
                description.set("Independent Android SDK for Fitbit Air over Bluetooth, with haptics, heart rate and device diagnostics.")
                url.set("https://github.com/ThoreKoritzius/fitbit-air")
                licenses {
                    license {
                        name.set("MIT License")
                        url.set("https://opensource.org/license/mit/")
                        distribution.set("repo")
                    }
                }
                developers {
                    developer {
                        id.set("ThoreKoritzius")
                        name.set("Thore Koritzius")
                        url.set("https://github.com/ThoreKoritzius")
                    }
                }
                scm {
                    url.set("https://github.com/ThoreKoritzius/fitbit-air")
                    connection.set("scm:git:https://github.com/ThoreKoritzius/fitbit-air.git")
                    developerConnection.set("scm:git:ssh://git@github.com/ThoreKoritzius/fitbit-air.git")
                }
            }
        }
    }
}
