package com.ttechapp.whereabouts;

/**
 * The location backend built on the platform {@code LocationManager}, without
 * Google Play services. Compiled when the Gradle property
 * {@code whereabouts.useGms} is {@code false}.
 */
final class LocationBackend {
  static final boolean USES_GMS = false;

  private LocationBackend() {}
}
