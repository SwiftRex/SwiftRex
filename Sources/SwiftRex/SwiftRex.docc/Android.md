# Android

Share everything up to the store with Android, and write the screens in Jetpack Compose.

## Overview

State, actions, behaviors, effects and navigation are plain Swift, so they build with the
[Swift SDK for Android](https://www.swift.org/documentation/articles/swift-sdk-for-android-getting-started.html)
(API level 28 and later). Kotlin dispatches actions, follows the state, and provides what only Android can: the screens
and the platform side of the environment.

Of the reactive bridges, use `SwiftRex.ReactiveConcurrency` or `SwiftRex.SwiftConcurrency`. Combine doesn't exist
there, and ReactiveSwift doesn't build.

SwiftRex doesn't include a view store for Compose yet: following the store from Kotlin takes a few JNI functions of
your own.

## Load the Swift library on the UI thread

Swift takes the thread that loads it as its main thread. If that isn't Android's UI thread, the app crashes at the first
`@MainActor` check, which making a ``Store`` does at once.

The `Android` folder of this repository is a small library that does it for you, before any of your code runs. Add the
module in `settings.gradle.kts`, from the checkout SwiftPM already made:

```kotlin
include(":swiftrex-android")
project(":swiftrex-android").projectDir = file("../swift/.build/checkouts/SwiftRex/Android")
```

depend on it in the app's `build.gradle.kts`:

```kotlin
dependencies { implementation(project(":swiftrex-android")) }
```

and name your library in `AndroidManifest.xml`, `MyApp` for `libMyApp.so`:

```xml
<application>
    <meta-data android:name="org.swiftrex.library" android:value="MyApp" />
</application>
```

Remove any `System.loadLibrary` of your own. If you'd rather load it yourself, do it in a `ContentProvider` or in
`Application.onCreate`, never on a background thread. In an app with several processes, the module loads the library only
in the main one.

## Effects

On Android, the UI thread runs a `Looper`, not Swift's main queue, and an effect's actions reach the store through that
queue. Making a ``Store`` has the `Looper` run it, so there is nothing to set up. Make the store on the UI thread.

## Keep the store in the process

Android destroys a screen when it rotates or changes language, and makes a new one. Keep the store in something that
lives as long as the process, and have each screen observe it when created and stop when destroyed.

- **Leaving the app:** Android can kill it soon after `onStop`. Dispatch an action there that saves what is pending.
- **Coming back after that:** keep in the saved instance state only what finds the place again, such as the routes and an
  id, and read the rest from storage.
- **Another language:** the process goes on with the old one. If the environment holds a `Locale`, make a new store from
  the current state with a new environment.

## Follow the state

`stateStream` calls an observer at once with the current state, and then within each dispatch that changes it.

- Use the state the observer receives. Observers are called in no particular order, so a copy kept by another one can be
  a change behind.
- Send Kotlin what changed, not the whole state, and in Compose read positions that move with a finger during layout.
- Don't build a large view state on every move. Project the part that moves on its own, as in <doc:StoreBuffer>.

## Share a feature

`@Feature` generates the view only where there is SwiftUI. Declare the view of a shared feature under a condition:

```swift
@Feature
public enum Movies {
    // State, Action, Environment, behavior(), and any ViewState with its maps: shared
    #if canImport(SwiftUI)
        public typealias Content = MoviesView
    #endif
}
```

Keep `ViewState`, `ViewAction`, `Environment` and `initialState(with:)` outside `#if`, or declare them in every branch of
one with an `#else`. A feature with no view on any platform needs nothing: it conforms to `HasBehavior`.
