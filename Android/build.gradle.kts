// No version here: inside an app, the app's Android Gradle plugin builds this module.
plugins { id("com.android.library") }

android {
    namespace = "org.swiftrex.android"
    compileSdk = 36
    defaultConfig { minSdk = 28 } // the lowest API level of the Swift SDK for Android
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}
