# Flutter release: keep reflection metadata used by plugins/serialization.
-keepattributes Signature,InnerClasses,EnclosingMethod,*Annotation*

# flutter_local_notifications / Gson reflection.
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer
