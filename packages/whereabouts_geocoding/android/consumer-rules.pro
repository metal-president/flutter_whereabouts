# Dart calls these classes through JNI, so R8 cannot see their uses.
-keep class com.t_tech_app.whereabouts_geocoding.** { *; }
