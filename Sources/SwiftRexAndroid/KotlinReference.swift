// SPDX-License-Identifier: Apache-2.0

#if os(Android)
    import CSwiftRexAndroid

    /// A Kotlin object, alive for as long as this is.
    ///
    /// `@unchecked`: a JNI global reference may be used and deleted from any thread, and this one never changes.
    final class KotlinReference: @unchecked Sendable {
        let object: jobject

        init(_ env: UnsafeMutablePointer<JNIEnv?>, _ object: jobject) {
            self.object = swiftrex_retain(env, object)
        }

        deinit {
            swiftrex_release(object)
        }
    }
#endif
