# FFmpegKit - keep all classes and native methods
# Required because ffmpeg_kit_16kb does not ship a consumer-rules.pro,
# so Flutter's R8 (isMinifyEnabled=true) strips these classes at release build.
-keep class com.arthenica.ffmpegkit.** { *; }
-keep class com.arthenica.smartexception.** { *; }

# Keep all JNI native method registrations
-keepclasseswithmembers class * {
    native <methods>;
}

# package:jni (used by gal) - keep JNI bridge classes
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }

-keep class ai.onnxruntime.** { *; }
