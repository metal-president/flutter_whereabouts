package com.ttechapp.whereabouts;

import static org.junit.Assert.assertFalse;

import org.junit.Test;

public class PlatformBackendTest {
  @Test
  public void doesNotUseGms() {
    assertFalse(LocationBackend.USES_GMS);
  }
}
