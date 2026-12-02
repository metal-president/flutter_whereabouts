# Dart calls these classes through JNI, and the system starts the service,
# so R8 cannot see all their uses.
-keep class com.t_tech_app.whereabouts_tracking_always.** { *; }
