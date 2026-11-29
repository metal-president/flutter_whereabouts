package com.ttechapp.whereabouts;

/**
 * The location backend built on Google Play services. Compiled when the
 * Gradle property {@code whereabouts.useGms} is {@code true} (the default).
 */
final class LocationBackend {
  static final boolean USES_GMS = true;

  private LocationBackend() {}
}
