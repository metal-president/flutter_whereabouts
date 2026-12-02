package com.t_tech_app.whereabouts_geofence;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertThrows;
import static org.junit.Assert.assertTrue;
import static org.robolectric.Shadows.shadowOf;

import android.os.Build;
import android.os.Looper;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import org.junit.After;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class SerialTest {
  @After
  public void tearDown() {
    Serial.reset();
  }

  @Test
  public void jobsRunOneAtATimeInOrder() {
    List<String> log = new ArrayList<>();
    Serial.Turn[] first = new Serial.Turn[1];
    Serial.run(
        turn -> {
          log.add("first");
          first[0] = turn;
        });
    Serial.run(
        turn -> {
          log.add("second");
          turn.end();
        });
    Serial.run(
        turn -> {
          log.add("third");
          turn.end();
        });
    assertEquals(List.of("first"), log);
    assertTrue(first[0].isCurrent());
    first[0].end();
    assertFalse(first[0].isCurrent());
    assertEquals(List.of("first", "second", "third"), log);
  }

  @Test
  public void endingTwiceStartsOnlyTheNextJob() {
    List<String> log = new ArrayList<>();
    Serial.Turn[] first = new Serial.Turn[1];
    Serial.run(turn -> first[0] = turn);
    Serial.run(turn -> log.add("second"));
    Serial.run(turn -> log.add("third"));
    first[0].end();
    first[0].end();
    assertEquals(List.of("second"), log);
  }

  @Test
  public void aJobThatNeverEndsIsGivenUpOn() {
    List<String> log = new ArrayList<>();
    Serial.Turn[] first = new Serial.Turn[1];
    Serial.run(turn -> first[0] = turn);
    Serial.Turn[] second = new Serial.Turn[1];
    Serial.run(
        turn -> {
          log.add("second");
          second[0] = turn;
        });
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(Serial.TIMEOUT_MILLIS));
    assertEquals(List.of("second"), log);
    // It stores nothing any more, and its late end changes nothing.
    assertFalse(first[0].isCurrent());
    first[0].end();
    assertTrue(second[0].isCurrent());
    Serial.run(turn -> log.add("third"));
    assertEquals(List.of("second"), log);
    second[0].end();
    assertEquals(List.of("second", "third"), log);
  }

  @Test
  public void manyJobsThatEndAtOnceDoNotNestOnTheStack() {
    Serial.Turn[] first = new Serial.Turn[1];
    Serial.run(turn -> first[0] = turn);
    int[] count = {0};
    for (int i = 0; i < 100_000; i++) {
      Serial.run(
          turn -> {
            count[0]++;
            turn.end();
          });
    }
    first[0].end();
    assertEquals(100_000, count[0]);
  }

  @Test
  public void aJobRunFirstRunsBeforeTheWaitingOnes() {
    List<String> log = new ArrayList<>();
    Serial.Turn[] first = new Serial.Turn[1];
    Serial.run(turn -> first[0] = turn);
    Serial.run(
        turn -> {
          log.add("waiting");
          turn.end();
        });
    Serial.runFirst(
        turn -> {
          log.add("first");
          turn.end();
        });
    assertEquals(List.of(), log);
    first[0].end();
    assertEquals(List.of("first", "waiting"), log);
  }

  @Test
  public void aJobThatThrowsLetsTheNextOneRun() {
    List<String> log = new ArrayList<>();
    assertThrows(
        IllegalStateException.class,
        () ->
            Serial.run(
                turn -> {
                  throw new IllegalStateException();
                }));
    Serial.run(
        turn -> {
          log.add("next");
          turn.end();
        });
    assertEquals(List.of(), log);
    shadowOf(Looper.getMainLooper()).idle();
    assertEquals(List.of("next"), log);
  }

  @Test
  public void aJobThatThrowsAfterEndingItsTurnLetsTheNextOneRun() {
    List<String> log = new ArrayList<>();
    Serial.Turn[] first = new Serial.Turn[1];
    Serial.run(turn -> first[0] = turn);
    Serial.run(
        turn -> {
          turn.end();
          throw new IllegalStateException();
        });
    Serial.run(
        turn -> {
          log.add("next");
          turn.end();
        });
    assertThrows(IllegalStateException.class, () -> first[0].end());
    assertEquals(List.of(), log);
    shadowOf(Looper.getMainLooper()).idle();
    assertEquals(List.of("next"), log);
  }
}
