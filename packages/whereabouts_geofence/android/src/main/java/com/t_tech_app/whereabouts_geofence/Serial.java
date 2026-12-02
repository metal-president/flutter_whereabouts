package com.t_tech_app.whereabouts_geofence;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.List;

/**
 * Runs jobs one at a time, in the order they came: each starts once the one
 * before it is done. The registrations with the system are changed this way,
 * so that each change starts from what the one before it left. Main thread
 * only.
 */
final class Serial {
  private Serial() {}

  /** A job: ends its turn once it is done. */
  interface Job {
    void run(@NonNull Turn turn);
  }

  /** The turn of a job. */
  static final class Turn {
    private final Runnable timeout = this::timedOut;
    private boolean ended;
    private final List<Runnable> onTimeout = new ArrayList<>();

    private Turn() {}

    /**
     * Runs {@code r} if the job runs out of time, in the order added, before
     * the next one starts. The turn is no longer current then.
     */
    void onTimeout(@NonNull Runnable r) {
      onTimeout.add(r);
    }

    private void timedOut() {
      if (ended) return;
      ended = true;
      try {
        for (Runnable r : onTimeout) r.run();
      } finally {
        if (running == this) next();
      }
    }

    /**
     * Whether the job still has its turn: false once it has ended it, or once
     * it ran out of time and the next job started. A job stores nothing
     * after that.
     */
    boolean isCurrent() {
      return !ended;
    }

    /** Ends the turn and starts the next job; later calls do nothing. */
    void end() {
      if (ended) return;
      ended = true;
      WhereaboutsGeofenceBridge.MAIN.removeCallbacks(timeout);
      if (running == this) next();
    }
  }

  /**
   * How long a job may run before the next one starts anyway. The system
   * answers in far less time.
   */
  static final long TIMEOUT_MILLIS = 30_000;

  private static final ArrayDeque<Job> waiting = new ArrayDeque<>();

  /** The turn of the running job; null while none runs. */
  @Nullable private static Turn running;

  /** Whether {@link #next} is starting jobs. */
  private static boolean starting;

  static void run(@NonNull Job job) {
    waiting.add(job);
    if (running == null) next();
  }

  /** Runs {@code job} before the other waiting jobs, after the running one. */
  static void runFirst(@NonNull Job job) {
    waiting.addFirst(job);
    if (running == null) next();
  }

  private static void next() {
    running = null;
    // A job that ends its turn at once starts the next one from this loop,
    // not from a call inside its own: many such jobs would overflow the stack.
    if (starting) return;
    starting = true;
    try {
      while (running == null) {
        Job job = waiting.poll();
        if (job == null) return;
        Turn turn = new Turn();
        running = turn;
        WhereaboutsGeofenceBridge.MAIN.postDelayed(turn.timeout, TIMEOUT_MILLIS);
        try {
          job.run(turn);
        } catch (RuntimeException e) {
          // The exception goes up (a bug, which usually ends the app); if the
          // app goes on, the jobs after it still run, also when the job had
          // ended its turn.
          WhereaboutsGeofenceBridge.MAIN.post(
              () -> {
                turn.end();
                if (running == null) next();
              });
          throw e;
        }
      }
    } finally {
      starting = false;
    }
  }

  /** Forgets every job. For tests. */
  static void reset() {
    Turn turn = running;
    running = null;
    if (turn != null) turn.end();
    waiting.clear();
    starting = false;
  }
}
