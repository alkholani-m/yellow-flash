# حماية مكتبة قراءة الباركود ML Kit
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.mlkit.**

# حماية محرك الكاميرا CameraX وحزمة mobile_scanner
-keep class androidx.camera.** { *; }
-keep interface androidx.camera.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }