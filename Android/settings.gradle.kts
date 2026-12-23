// Only for building this module on its own (CI). An app includes the module from its own settings file; see the
// "Android" article in the documentation.
pluginManagement {
    repositories { google(); mavenCentral(); gradlePluginPortal() }
    plugins { id("com.android.library") version "9.5.3" }
}
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "swiftrex-android"
