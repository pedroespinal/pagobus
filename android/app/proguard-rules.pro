# flutter_local_notifications stores scheduled notifications with Gson; R8 must
# keep the generic type information or they fail in release builds.
-keepattributes Signature
-keepattributes *Annotation*
-keep class com.dexterous.** { *; }
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
