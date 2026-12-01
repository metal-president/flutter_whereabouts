# Dart calls these classes through JNI, and the system starts the receivers,
# so R8 cannot see all their uses.
-keep class com.t_tech_app.whereabouts_geofence.** { *; }
