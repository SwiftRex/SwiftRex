// Only for building these modules on their own (CI). An app includes them from its own settings file; see the
// "Android" article in the documentation.
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
    plugins {
        id("com.android.library") version "9.5.3"
        id("org.jetbrains.kotlin.plugin.compose") version "2.5.0"
    }
}
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "swiftrex-android"
include(":compose")
