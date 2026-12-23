// SPDX-License-Identifier: Apache-2.0
package org.swiftrex.android;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;

/**
 * Loads the app's Swift library on the UI thread, before any of the app's own code runs.
 *
 * <p>Swift takes the thread that loads it as its main thread. Loaded from another one, the app crashes at the first
 * {@code @MainActor} check, which a SwiftRex store makes at once. Android creates content providers on the UI thread
 * before {@code Application.onCreate}, so a provider is where this can't go wrong.
 *
 * <p>The app names its library in its manifest, inside {@code <application>}:
 *
 * <pre>{@code <meta-data android:name="org.swiftrex.library" android:value="MyApp" />}</pre>
 */
public final class SwiftLoader extends ContentProvider {
    private static final String LIBRARY = "org.swiftrex.library";

    @Override
    public boolean onCreate() {
        System.loadLibrary(libraryName(getContext()));
        return true;
    }

    private static String libraryName(Context context) {
        String name = null;
        try {
            Bundle metaData = context.getPackageManager()
                .getApplicationInfo(context.getPackageName(), PackageManager.GET_META_DATA)
                .metaData;
            name = metaData == null ? null : metaData.getString(LIBRARY);
        } catch (PackageManager.NameNotFoundException impossible) {
            // An app always finds itself.
        }
        if (name == null) {
            throw new IllegalStateException(
                "SwiftRex doesn't know which library holds the app's Swift code. Add <meta-data android:name=\"" + LIBRARY
                    + "\" android:value=\"MyApp\" /> to <application> in AndroidManifest.xml, for libMyApp.so.");
        }
        return name;
    }

    // It provides no content.

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] arguments, String order) {
        return null;
    }

    @Override
    public String getType(Uri uri) {
        return null;
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        return null;
    }

    @Override
    public int delete(Uri uri, String selection, String[] arguments) {
        return 0;
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] arguments) {
        return 0;
    }
}
