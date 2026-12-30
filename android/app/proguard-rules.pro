# =============================================================================
# ProGuard / R8 Release Hardening Rules — SOS Safe Family (Task 4.2)
# =============================================================================

# 1. Giữ nguyên lớp native của ứng dụng (MainActivity, RASP, Android Keystore ECDSA P-256,
#    EncryptedLocalDatabaseHelper và toàn bộ MethodChannel handlers).
-keep class vn.atbm.sos.sos_safe_family.** { *; }

# 2. Giữ các điểm vào Flutter Engine & Plugins trọng yếu
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# 3. Foreground Service (theo dõi vị trí & SOS chạy nền)
-keep class com.pravera.flutter_foreground_task.** { *; }

# 4. Secure Storage (Android Keystore RSA OAEP + AES-GCM) & Tink
-keep class com.it_nomads.fluttersecurestorage.** { *; }
-keep class com.google.crypto.tink.** { *; }
-dontwarn com.google.crypto.tink.**

# 5. WebRTC VoIP P2P Audio (JNI callbacks không được đổi tên)
-keep class org.webrtc.** { *; }
-keep class com.cloudwebrtc.webrtc.** { *; }
-dontwarn org.webrtc.**

# 6. BiometricPrompt / Local Auth
-keep class androidx.biometric.** { *; }
-keep class io.flutter.plugins.localauth.** { *; }

# 7. Firebase Auth & FCM
-keep class com.google.firebase.** { *; }
-dontwarn com.google.firebase.**
-dontwarn com.google.android.gms.**

# 8. Notifications & Geolocator plugins
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.baseflow.geolocator.** { *; }

# 9. Loại bỏ log nhạy cảm (Log.v / Log.d / Log.i) trong bản release
-assumenosideeffects class android.util.Log {
    public static boolean isLoggable(java.lang.String, int);
    public static int v(...);
    public static int d(...);
    public static int i(...);
}

# 10. Giữ metadata tối thiểu để không làm gãy Kotlin coroutines / serialization / crash line mapping
-keepattributes SourceFile,LineNumberTable
-keepattributes Signature,InnerClasses,EnclosingMethod,RuntimeVisibleAnnotations
-keep class kotlin.Metadata { *; }
-keepclassmembers class kotlinx.coroutines.** {
    volatile <fields>;
}

# 11. Chặn cảnh báo phụ thuộc tùy chọn (compile-only annotations / Play Core)
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn com.google.android.play.core.**
-dontwarn java.lang.invoke.StringConcatFactory
-keep class net.zetetic.database.** { *; }
