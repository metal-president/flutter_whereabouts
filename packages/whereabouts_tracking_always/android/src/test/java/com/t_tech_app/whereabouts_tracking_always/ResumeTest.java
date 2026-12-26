package com.t_tech_app.whereabouts_tracking_always;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertTrue;
import static org.robolectric.Shadows.shadowOf;

import android.Manifest;
import android.app.Application;
import android.app.Notification;
import android.content.Context;
import android.content.Intent;
import android.location.Location;
import android.os.Build;
import android.os.Looper;
import androidx.annotation.NonNull;
import java.util.ArrayList;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowLog;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class ResumeTest {
  /** A position as kept on the device. */
  private static final String POSITION =
      "{\"lat\":35.6812,\"lng\":139.7671,\"acc\":5,\"time\":1700000000000}";

  private Application app;

  static final class Codes implements WhereaboutsTrackingAlwaysBridge.Listener {
    final List<Integer> codes = new ArrayList<>();

    @Override
    public void onEvent(int code, String message) {
      codes.add(code);
    }
  }

  static final class Events implements WhereaboutsTrackingAlwaysBridge.EventListener {
    final List<String> events = new ArrayList<>();

    @Override
    public void onEvent(@NonNull String json) {
      events.add(json);
    }
  }

  /** Records the starts and stops of the background isolate. */
  static final class FakeBackground implements Delivery.Background {
    int starts;
    int stops;

    @Override
    public boolean start(@NonNull Context context, long dispatcher) {
      starts++;
      return true;
    }

    @Override
    public void stop() {
      stops++;
    }
  }

  private FakeBackground background;

  @Before
  public void setUp() {
    app = RuntimeEnvironment.getApplication();
    app.getSharedPreferences(ResumeStore.NAME, Context.MODE_PRIVATE).edit().clear().commit();
    WhereaboutsTrackingAlwaysBridge.context = app;
    WhereaboutsTrackingAlwaysBridge.reset();
    Delivery.reset();
    Delivery.background = background = new FakeBackground();
  }

  private static void idle() {
    shadowOf(Looper.getMainLooper()).idle();
  }

  private void grantAlways() {
    shadowOf(app)
        .grantPermissions(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_BACKGROUND_LOCATION);
  }

  private static void startResume(long id, long engine, Codes codes) {
    WhereaboutsTrackingAlwaysBridge.start(
        id, engine, "channel", "Channel", "Recording", null, null, 5, false, false, false,
        4, 10, 3000, -1, 0, 0, 0, 0, codes);
  }

  private TrackingAlwaysService runService() {
    Intent intent = shadowOf(app).getNextStartedService();
    assertNotNull("the bridge started no service", intent);
    return Robolectric.buildService(TrackingAlwaysService.class, intent)
        .create()
        .startCommand(0, 1)
        .get();
  }

  private static Location location(double latitude) {
    Location l = new Location("gps");
    l.setLatitude(latitude);
    l.setLongitude(139.76);
    l.setAccuracy(5);
    l.setTime(1_700_000_000_000L);
    return l;
  }

  @Test
  public void resumeNeedsBackgroundLocation() {
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    Codes codes = new Codes();
    startResume(1, 7, codes);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.BACKGROUND_PERMISSION_MISSING), codes.codes);
    assertNull(ResumeStore.active(app));
  }

  @Test
  public void resumeNeedsAHandler() {
    grantAlways();
    Codes codes = new Codes();
    startResume(1, 7, codes);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.HANDLER_MISSING), codes.codes);
  }

  @Test
  public void resumeStoresTheSettingsUntilTheWatchStops() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    Codes codes = new Codes();
    startResume(1, 7, codes);
    idle();
    runService();
    TrackingConfig stored = ResumeStore.active(app);
    assertNotNull(stored);
    assertEquals(4, stored.accuracy);
    assertEquals(3000, stored.intervalMillis);
    assertEquals("Recording", stored.notification.title);

    WhereaboutsTrackingAlwaysBridge.update(1, 7, 2, 50, 10000, 2000, 0, 0, 0, 0);
    WhereaboutsTrackingAlwaysBridge.updateNotification(
        1, 7, "channel", "Channel", "Recording", "2 km", null, 5, false);
    idle();
    stored = ResumeStore.active(app);
    assertEquals(2, stored.accuracy);
    assertEquals(50, stored.distanceFilter, 0);
    assertEquals(2000, stored.minIntervalMillis);
    assertEquals("2 km", stored.notification.text);

    WhereaboutsTrackingAlwaysBridge.stop(1, 7);
    idle();
    assertNull(ResumeStore.active(app));
    assertFalse(WhereaboutsTrackingAlwaysBridge.isRunning());
  }

  @Test
  public void theEngineGoingAwayHandsOverToTheTracker() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    startResume(1, 7, new Codes());
    idle();
    TrackingAlwaysService service = runService();
    WhereaboutsTrackingAlwaysBridge.onEngineGone(7);
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
    assertTrue(WhereaboutsTrackingAlwaysBridge.isRunning());
    assertFalse(shadowOf(service).isStoppedBySelf());
    assertEquals(5, shadowOf(service).getLastForegroundNotificationId());

    // A new watch takes over.
    Codes codes = new Codes();
    startResume(2, 8, codes);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), codes.codes);
    assertFalse(WhereaboutsTrackingAlwaysBridge.isTracking());
  }

  @Test
  public void aRestartedServiceResumesTheStoredTracking() {
    grantAlways();
    TrackingConfig config =
        new TrackingConfig(
            3,
            0,
            5000,
            -1,
            0,
            new NotificationSpec(9, false, "channel", "Channel", "Resumed", null, null),
            false);
    ResumeStore.setActive(app, config);
    TrackingAlwaysService service =
        Robolectric.buildService(TrackingAlwaysService.class).create().startCommand(0, 1).get();
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
    assertEquals(9, shadowOf(service).getLastForegroundNotificationId());
    Notification n = shadowOf(service).getLastForegroundNotification();
    assertEquals("Resumed", n.extras.getString(Notification.EXTRA_TITLE));
    assertTrue(WhereaboutsTrackingAlwaysBridge.shouldRestart(service));
  }

  @Test
  public void aRestartedServiceWithoutStoredTrackingStops() {
    TrackingAlwaysService service =
        Robolectric.buildService(TrackingAlwaysService.class).create().startCommand(0, 1).get();
    assertTrue(shadowOf(service).isStoppedBySelf());
    assertFalse(WhereaboutsTrackingAlwaysBridge.shouldRestart(service));
  }

  @Test
  public void stopAllEndsSessionsAndTracking() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    Codes codes = new Codes();
    startResume(1, 7, codes);
    idle();
    TrackingAlwaysService service = runService();
    WhereaboutsTrackingAlwaysBridge.stopAll();
    idle();
    assertEquals(
        List.of(WhereaboutsTrackingAlwaysBridge.STARTED, WhereaboutsTrackingAlwaysBridge.STOPPED),
        codes.codes);
    assertNull(ResumeStore.active(app));
    assertTrue(shadowOf(service).isStoppedBySelf());
    assertFalse(WhereaboutsTrackingAlwaysBridge.isRunning());
  }

  @Test
  public void stoppingOneOfTwoResumingWatchesKeepsTheOther() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    startResume(1, 7, new Codes());
    WhereaboutsTrackingAlwaysBridge.start(
        2, 7, "channel", "Channel", "Second", null, null, 6, false, false, false, 1, 0,
        60000, -1, 0, 0, 0, 0, new Codes());
    idle();
    runService();
    assertEquals("Second", ResumeStore.active(app).notification.title);
    WhereaboutsTrackingAlwaysBridge.stop(2, 7);
    idle();
    assertEquals("Recording", ResumeStore.active(app).notification.title);
    assertEquals(4, ResumeStore.active(app).accuracy);
  }

  @Test
  public void stopAllIsReportedAtOnce() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    startResume(1, 7, new Codes());
    idle();
    runService();
    assertTrue(WhereaboutsTrackingAlwaysBridge.isRunning());
    WhereaboutsTrackingAlwaysBridge.stopAll();
    assertFalse(WhereaboutsTrackingAlwaysBridge.isRunning());
  }

  @Test
  public void appStartResumesStoredTracking() {
    grantAlways();
    ResumeStore.setActive(
        app,
        new TrackingConfig(
            3,
            0,
            5000,
            -1,
            0,
            new NotificationSpec(9, false, null, null, null, null, null),
            false));
    WhereaboutsTrackingAlwaysBridge.onAppStart();
    assertNotNull(shadowOf(app).getNextStartedService());
    assertTrue("reported while the service starts", WhereaboutsTrackingAlwaysBridge.isRunning());
  }

  @Test
  public void stopAllWithoutTrackingRecordsNothing() {
    WhereaboutsTrackingAlwaysBridge.stopAll();
    idle();
    assertNull(WhereaboutsTrackingAlwaysBridge.lastEnd());
  }

  @Test
  public void stopAllIsRecordedAtOnce() throws Exception {
    ResumeStore.setActive(
        app,
        new TrackingConfig(
            3,
            0,
            5000,
            -1,
            0,
            new NotificationSpec(9, false, null, null, null, null, null),
            false));
    WhereaboutsTrackingAlwaysBridge.stopAll();
    assertEquals("stopped", new JSONObject(WhereaboutsTrackingAlwaysBridge.lastEnd()).getString("reason"));
  }

  @Test
  public void appStartWithoutBackgroundLocationDoesNotResume() {
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    ResumeStore.setActive(
        app,
        new TrackingConfig(
            3,
            0,
            5000,
            -1,
            0,
            new NotificationSpec(9, false, null, null, null, null, null),
            false));
    WhereaboutsTrackingAlwaysBridge.onAppStart();
    assertNull(shadowOf(app).getNextStartedService());
    assertTrue(WhereaboutsTrackingAlwaysBridge.lastEnd().contains("permissionMissing"));
    assertNull(ResumeStore.active(app));
  }

  @Test
  public void locationsThatAreNotFiniteAreDroppedOrLeftOut() throws Exception {
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Location noAccuracy = new Location("gps");
    noAccuracy.setLatitude(35.1);
    noAccuracy.setLongitude(139.76);
    Delivery.enqueue(app, noAccuracy);
    Location nanLatitude = location(Double.NaN);
    Delivery.enqueue(app, nanLatitude);
    Location infiniteAccuracy = location(35.1);
    infiniteAccuracy.setAccuracy(Float.POSITIVE_INFINITY);
    Delivery.enqueue(app, infiniteAccuracy);
    assertEquals(0, receiver.events.size());

    Location partial = location(35.2);
    partial.setSpeed(Float.NaN);
    partial.setAltitude(Double.POSITIVE_INFINITY);
    partial.setBearing(90);
    Delivery.enqueue(app, partial);
    assertEquals(1, receiver.events.size());
    JSONObject event = new JSONObject(receiver.events.get(0));
    assertEquals(35.2, event.getDouble("lat"), 0);
    assertFalse(event.has("speed"));
    assertFalse(event.has("alt"));
    assertEquals(90, event.getDouble("heading"), 0);
  }

  @Test
  public void deliveryStartsTheBackgroundIsolateWithoutReceiver() throws Exception {
    ResumeStore.setHandles(app, 11, 22);
    Delivery.enqueue(app, location(35.1));
    assertEquals(1, background.starts);
    Events headless = new Events();
    Delivery.addReceiver(1, 99, true, headless);
    assertEquals(1, headless.events.size());
    JSONObject event = new JSONObject(headless.events.get(0));
    assertEquals(35.1, event.getDouble("lat"), 0);
    assertEquals(1_700_000_000_000L, event.getLong("time"));
    assertEquals("gps", event.getString("provider"));

    // The current receiver keeps the events, so none is handled twice; the
    // next one gets what is unhandled once it is gone.
    Events app = new Events();
    Delivery.addReceiver(2, 7, false, app);
    assertEquals(0, app.events.size());
    Delivery.removeReceiver(1);
    assertEquals(1, app.events.size());
    Delivery.acknowledge(event.getLong("seq"));
    assertEquals(0, Delivery.queued());

    Delivery.trackingEnded();
    assertEquals(1, background.stops);
  }

  @Test
  public void deliveryResendsToTheNextReceiver() {
    ResumeStore.setHandles(app, 11, 22);
    Events first = new Events();
    Events second = new Events();
    Delivery.addReceiver(1, 7, false, first);
    Delivery.addReceiver(2, 8, false, second);
    Delivery.enqueue(app, location(35.1));
    Delivery.enqueue(app, location(35.2));
    assertEquals(2, first.events.size());
    Delivery.removeReceiver(1);
    assertEquals(2, second.events.size());
    assertEquals(0, background.starts);
  }

  @Test
  public void devicePendingPositionsSurviveTheProcess() throws Exception {
    Delivery.loadPending(app, true);
    Delivery.enqueue(app, location(35.1));
    Delivery.enqueue(app, location(35.2));
    java.io.File file =
        new java.io.File(app.getNoBackupFilesDir(), "whereabouts_tracking_always_pending.json");
    Delivery.saveNow();
    assertTrue(file.exists());

    // A new process: the positions come back, renumbered.
    Delivery.reset();
    Delivery.background = background;
    // Read with the settings no longer stored: they stay on the device until handled.
    Delivery.loadPending(app, false);
    assertEquals(2, Delivery.queued());
    assertEquals("a launch starts no background isolate", 0, background.starts);
    Delivery.saveNow();
    assertTrue(file.exists());
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    assertEquals(2, receiver.events.size());
    JSONObject first = new JSONObject(receiver.events.get(0));
    assertEquals(35.1, first.getDouble("lat"), 0);
    Delivery.acknowledge(first.getLong("seq"));
    Delivery.acknowledge(new JSONObject(receiver.events.get(1)).getLong("seq"));
    Delivery.saveNow();
    assertFalse("removed once handled", file.exists());
  }

  private java.io.File pendingFile() {
    return new java.io.File(
        app.getNoBackupFilesDir(), "whereabouts_tracking_always_pending.json");
  }

  private java.io.File tempFile() {
    return new java.io.File(pendingFile().getPath() + ".tmp");
  }

  private static void write(java.io.File file, String text) throws Exception {
    java.nio.file.Files.write(file.toPath(), text.getBytes());
  }

  /** The latitudes in the file of the waiting positions. */
  private List<Double> savedLatitudes() throws Exception {
    JSONArray saved =
        new JSONArray(new String(java.nio.file.Files.readAllBytes(pendingFile().toPath())));
    List<Double> latitudes = new ArrayList<>();
    for (int i = 0; i < saved.length(); i++) {
      latitudes.add(saved.getJSONObject(i).getDouble("lat"));
    }
    return latitudes;
  }

  private static List<Double> latitudes(Events receiver) throws Exception {
    List<Double> latitudes = new ArrayList<>();
    for (String json : receiver.events) latitudes.add(new JSONObject(json).getDouble("lat"));
    return latitudes;
  }

  @Test
  public void anUnreadableFileIsLeftAloneAndReadLater() throws Exception {
    // A folder in its place cannot be read as a file.
    java.io.File file = pendingFile();
    assertTrue(file.mkdir());
    Delivery.loadPending(app, true);
    Delivery.enqueue(app, location(35.1));
    Delivery.saveNow();
    assertTrue(file.isDirectory());
    assertEquals(1, Delivery.queued());

    assertTrue(file.delete());
    write(file, "[" + POSITION + "]");
    Delivery.saveNow();
    assertEquals(2, Delivery.queued());
    assertEquals(List.of(35.6812, 35.1), savedLatitudes());

    // The older one first, also for a receiver.
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    assertEquals(List.of(35.6812, 35.1), latitudes(receiver));
  }

  @Test
  public void positionsReadLaterGoToTheReceiver() throws Exception {
    java.io.File file = pendingFile();
    assertTrue(file.mkdir());
    Delivery.loadPending(app, true);
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Delivery.enqueue(app, location(35.1));
    Delivery.saveNow();
    assertEquals(List.of(35.1), latitudes(receiver));

    assertTrue(file.delete());
    write(file, "[" + POSITION + "]");
    Delivery.saveNow();
    assertEquals(List.of(35.1, 35.6812), latitudes(receiver));

    // Each one once.
    Delivery.enqueue(app, location(35.2));
    assertEquals(List.of(35.1, 35.6812, 35.2), latitudes(receiver));
  }

  @Test
  public void theOldestAreDroppedWhenPositionsAreReadLater() throws Exception {
    java.io.File file = pendingFile();
    assertTrue(file.mkdir());
    Delivery.loadPending(app, true);
    Delivery.enqueue(app, location(35.1));
    Delivery.enqueue(app, location(35.2));

    assertTrue(file.delete());
    JSONArray saved = new JSONArray();
    for (int i = 0; i < Delivery.LIMIT; i++) {
      saved.put(new JSONObject(POSITION).put("lat", 10 + i));
    }
    write(file, saved.toString());
    Delivery.saveNow();
    List<Double> latitudes = savedLatitudes();
    assertEquals(Delivery.LIMIT, latitudes.size());
    assertEquals(12, latitudes.get(0), 0);
    assertEquals(List.of(35.1, 35.2), latitudes.subList(Delivery.LIMIT - 2, Delivery.LIMIT));
  }

  @Test
  public void aBrokenFileIsRemovedAndSavingGoesOn() throws Exception {
    // Cut off, empty, not a list, and a list with something else than a
    // position.
    for (String text :
        List.of("[" + POSITION + ",{\"lat\":35.6812", "", POSITION, "[" + POSITION + ",1]")) {
      write(pendingFile(), text);
      Delivery.reset();
      Delivery.loadPending(app, true);
      assertEquals(text, 0, Delivery.queued());
      Delivery.awaitWriter();
      assertFalse(text, pendingFile().exists());

      Delivery.enqueue(app, location(35.1));
      Delivery.saveNow();
      Delivery.saveNow();
      assertEquals(text, 1, Delivery.queued());
      assertEquals(text, List.of(35.1), savedLatitudes());
    }
  }

  @Test
  public void onlyPositionsFromTheDeviceStayThereWithoutPersist() throws Exception {
    write(pendingFile(), "[" + POSITION + "]");
    Delivery.loadPending(app, false);
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Delivery.enqueue(app, location(35.1));
    Delivery.saveNow();
    assertEquals(2, Delivery.queued());
    assertEquals(List.of(35.6812), savedLatitudes());

    Delivery.acknowledge(new JSONObject(receiver.events.get(0)).getLong("seq"));
    Delivery.saveNow();
    assertEquals(1, Delivery.queued());
    assertFalse(pendingFile().exists());
  }

  @Test
  public void positionsKeptOnTheDeviceStayThereWhenPersistEnds() throws Exception {
    write(pendingFile(), "[" + POSITION + "]");
    Delivery.loadPending(app, true);
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Delivery.enqueue(app, location(35.1));
    Delivery.saveNow();
    assertEquals(List.of(35.6812, 35.1), savedLatitudes());

    // Tracking set up again without it: only new positions are not kept.
    Delivery.loadPending(app, false);
    Delivery.enqueue(app, location(35.2));
    Delivery.acknowledge(new JSONObject(receiver.events.get(0)).getLong("seq"));
    Delivery.saveNow();
    assertEquals(2, Delivery.queued());
    assertEquals(List.of(35.1), savedLatitudes());
  }

  @Test
  public void aTemporaryFileLeftBehindIsRemovedAtTheStart() throws Exception {
    // Left by a process that ended while it wrote.
    write(tempFile(), "[" + POSITION);
    Delivery.loadPending(app, true);
    Delivery.awaitWriter();
    assertFalse(tempFile().exists());
  }

  @Test
  public void aFailedWriteLeavesNoTemporaryFile() throws Exception {
    Delivery.loadPending(app, true);
    // It cannot take the place of a folder that is not empty.
    assertTrue(new java.io.File(pendingFile(), "a").mkdirs());
    Delivery.enqueue(app, location(35.1));
    Delivery.saveNow();
    assertTrue(pendingFile().isDirectory());
    assertFalse(tempFile().exists());
  }

  @Test
  public void stopRemovesTheFiles() throws Exception {
    Delivery.loadPending(app, true);
    Delivery.awaitWriter();
    write(pendingFile(), "[" + POSITION + "]");
    write(tempFile(), "[" + POSITION);
    Delivery.clear(app);
    Delivery.awaitWriter();
    assertFalse(pendingFile().exists());
    assertFalse(tempFile().exists());
  }

  @Test
  public void aBrokenFileLogsNoPositions() throws Exception {
    // Cut off, not a list, and a list with something else than a position.
    for (String text :
        List.of("[" + POSITION + ",{\"lat\":35.6812", POSITION, "[[" + POSITION + "]]")) {
      write(pendingFile(), text);
      Delivery.reset();
      ShadowLog.clear();
      Delivery.loadPending(app, true);
      List<ShadowLog.LogItem> logs = ShadowLog.getLogsForTag("whereabouts_tracking_always");
      assertEquals(text, 1, logs.size());
      assertNull(text, logs.get(0).throwable);
      assertEquals(
          "Removed the positions kept on the device, which were broken: JSONException.",
          logs.get(0).msg);
      Delivery.awaitWriter();
    }
  }

  @Test
  public void stopFromTheHandlerKeepsItsIsolateUntilItIsDone() {
    ResumeStore.setHandles(app, 11, 22);
    Delivery.enqueue(app, location(35.1));
    Delivery.trackingEnded();
    Events headless = new Events();
    Delivery.addReceiver(1, 99, true, headless);
    assertEquals(1, headless.events.size());
    Delivery.clear(app);
    assertEquals("still handling", 0, background.stops);
    Delivery.acknowledge(1);
    assertEquals(1, background.stops);
  }

  @Test
  public void theIsolateStopsAfterAReceiverThatLeftEventsUnacknowledged() {
    ResumeStore.setHandles(app, 11, 22);
    Events appIsolate = new Events();
    Delivery.addReceiver(1, 7, false, appIsolate);
    Delivery.enqueue(app, location(35.1));
    Delivery.enqueue(app, location(35.2));
    assertEquals(2, appIsolate.events.size());
    // The app isolate goes away without acknowledging: the background
    // isolate starts for the events.
    Delivery.removeReceivers(7);
    assertEquals(1, background.starts);
    Delivery.clear(app);
    Delivery.trackingEnded();
    assertEquals(1, background.stops);
  }

  @Test
  public void eventsPushedOutOfTheQueueAreNotWaitedFor() {
    ResumeStore.setHandles(app, 11, 22);
    // No receiver yet: the background isolate starts.
    Delivery.enqueue(app, location(35.0));
    assertEquals(1, background.starts);
    Events headless = new Events();
    Delivery.addReceiver(1, 99, true, headless);
    int extra = 5;
    for (int i = 0; i < Delivery.LIMIT + extra - 1; i++) Delivery.enqueue(app, location(35.1));
    Delivery.trackingEnded();
    assertEquals(Delivery.LIMIT, Delivery.queued());
    // The isolate handles what is left in the queue; the first ones, pushed
    // out, never come back.
    for (long seq = extra + 1; seq <= Delivery.LIMIT + extra; seq++) Delivery.acknowledge(seq);
    assertEquals(0, Delivery.queued());
    assertEquals(1, background.stops);
  }

  @Test
  public void stopFromTheHandlerWaitsForEveryEventSent() {
    ResumeStore.setHandles(app, 11, 22);
    Delivery.enqueue(app, location(35.1));
    Delivery.enqueue(app, location(35.2));
    Delivery.enqueue(app, location(35.3));
    Delivery.trackingEnded();
    Events headless = new Events();
    Delivery.addReceiver(1, 99, true, headless);
    assertEquals(3, headless.events.size());
    Delivery.clear(app);
    Delivery.acknowledge(1);
    Delivery.acknowledge(2);
    assertEquals("still handling the third", 0, background.stops);
    Delivery.acknowledge(3);
    assertEquals(1, background.stops);
  }

  /** The last event sent to {@code receiver}. */
  private static JSONObject last(Events receiver) throws Exception {
    return new JSONObject(receiver.events.get(receiver.events.size() - 1));
  }

  @Test
  public void failuresAreCountedForTheNextReceiverAndOnTheDevice() throws Exception {
    Delivery.loadPending(app, true);
    Events first = new Events();
    Delivery.addReceiver(1, 7, false, first);
    Delivery.enqueue(app, location(35.1));
    Delivery.enqueue(app, location(35.2));
    assertEquals(0, new JSONObject(first.events.get(0)).getInt("attempts"));
    long seq = new JSONObject(first.events.get(0)).getLong("seq");
    Delivery.failed(seq, 1);
    // The receiver tries it again itself.
    assertEquals(2, first.events.size());

    Events second = new Events();
    Delivery.addReceiver(2, 8, false, second);
    Delivery.removeReceiver(1);
    assertEquals(2, second.events.size());
    assertEquals(1, new JSONObject(second.events.get(0)).getInt("attempts"));
    assertEquals(35.1, new JSONObject(second.events.get(0)).getDouble("lat"), 0);
    assertEquals(0, new JSONObject(second.events.get(1)).getInt("attempts"));

    // The process ends.
    Delivery.failed(seq, 2);
    Delivery.saveNow();
    Delivery.reset();
    Delivery.loadPending(app, true);
    Events next = new Events();
    Delivery.addReceiver(3, 9, false, next);
    assertEquals(2, next.events.size());
    assertEquals(2, new JSONObject(next.events.get(0)).getInt("attempts"));
    assertEquals(0, new JSONObject(next.events.get(1)).getInt("attempts"));
  }

  @Test
  public void aFailureOfAnEventThatIsGoneIsIgnored() throws Exception {
    Delivery.loadPending(app, true);
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Delivery.enqueue(app, location(35.1));
    long seq = last(receiver).getLong("seq");
    Delivery.clear(app);
    Delivery.failed(seq, 1);
    Delivery.saveNow();
    assertEquals(0, Delivery.queued());
    assertFalse(pendingFile().exists());
  }

  @Test
  public void eventsOnlyInMemoryHaveNoAttempts() throws Exception {
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Delivery.enqueue(app, location(35.1));
    assertFalse(last(receiver).has("attempts"));
  }

  @Test
  public void aFileWithoutAttemptsIsRead() throws Exception {
    write(pendingFile(), "[" + POSITION + "]");
    Delivery.loadPending(app, false);
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    assertEquals(0, last(receiver).getInt("attempts"));
    assertEquals(35.6812, last(receiver).getDouble("lat"), 0);
  }

  @Test
  public void stopTellsTheReceiverNotToTryAgain() throws Exception {
    ResumeStore.setHandles(app, 11, 22);
    Delivery.loadPending(app, true);
    Delivery.enqueue(app, location(35.1));
    Events headless = new Events();
    Delivery.addReceiver(1, 99, true, headless);
    long seq = last(headless).getLong("seq");
    Delivery.failed(seq, 1);
    Delivery.trackingEnded();
    Delivery.clear(app);
    assertEquals("stopped", last(headless).getString("type"));
    assertEquals(seq, last(headless).getLong("seq"));
    assertEquals("until it has acknowledged it", 0, background.stops);
    Delivery.acknowledge(seq);
    assertEquals(1, background.stops);
    Delivery.saveNow();
    assertFalse(pendingFile().exists());
  }

  @Test
  public void stopWithNothingInFlightSendsNothing() {
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Delivery.clear(app);
    assertEquals(0, receiver.events.size());
  }

  @Test
  public void withoutItsHandlerTheIsolateEndsAndThePositionsWait() throws Exception {
    ResumeStore.setHandles(app, 11, 22);
    Delivery.loadPending(app, true);
    Delivery.enqueue(app, location(35.1));
    Delivery.addReceiver(1, 99, true, new Events());
    Delivery.handlerMissing(1, 22);
    assertEquals(1, background.stops);
    // Not started again for the same handler.
    Delivery.enqueue(app, location(35.2));
    assertEquals(1, background.starts);
    assertEquals(2, Delivery.queued());

    // The app sets its handler again and gets them.
    ResumeStore.setHandles(app, 11, 33);
    Events appIsolate = new Events();
    Delivery.addReceiver(2, 7, false, appIsolate);
    assertEquals(2, appIsolate.events.size());
    // It ends too: the isolate starts, with the new handler.
    Delivery.removeReceivers(7);
    assertEquals(2, background.starts);
  }

  @Test
  public void withoutItsHandlerTheIsolateStartsOnceAlsoInMemory() throws Exception {
    ResumeStore.setHandles(app, 11, 22);
    Delivery.loadPending(app, false);
    Delivery.enqueue(app, location(35.1));
    Delivery.addReceiver(1, 99, true, new Events());
    Delivery.handlerMissing(1, 22);
    for (int i = 0; i < 5; i++) Delivery.enqueue(app, location(35.2 + i / 100.0));
    assertEquals(1, background.starts);
    assertEquals(6, Delivery.queued());
    // The app sets its handler: the next time, the isolate starts again.
    ResumeStore.setHandles(app, 11, 33);
    Delivery.enqueue(app, location(35.3));
    assertEquals(2, background.starts);
  }

  @Test
  public void aMissingHandlerIsReportedByTheCurrentIsolateOnly() {
    ResumeStore.setHandles(app, 11, 22);
    Events appIsolate = new Events();
    Delivery.addReceiver(1, 7, false, appIsolate);
    Delivery.enqueue(app, location(35.1));
    Delivery.handlerMissing(5, 22);
    assertEquals(0, background.stops);
    Delivery.removeReceivers(7);
    assertEquals(1, background.starts);
  }

  @Test
  public void memoryPendingPositionsWriteNothing() throws Exception {
    Delivery.loadPending(app, false);
    Delivery.enqueue(app, location(35.1));
    Delivery.saveNow();
    assertFalse(
        new java.io.File(app.getNoBackupFilesDir(), "whereabouts_tracking_always_pending.json").exists());
  }

  @Test
  public void stopAllRemovesTheKeptPositions() throws Exception {
    Delivery.loadPending(app, true);
    Delivery.enqueue(app, location(35.1));
    Delivery.saveNow();
    WhereaboutsTrackingAlwaysBridge.stopAll();
    idle();
    assertEquals(0, Delivery.queued());
    Delivery.saveNow();
    assertFalse(
        new java.io.File(app.getNoBackupFilesDir(), "whereabouts_tracking_always_pending.json").exists());
  }

  @Test
  public void thePendingSettingIsStored() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    WhereaboutsTrackingAlwaysBridge.start(
        1, 7, "channel", "Channel", "t", null, null, 5, false, true, true, 3, 0, 5000, -1,
        0, 0, 0, 0, new Codes());
    idle();
    assertTrue(ResumeStore.active(app).persistPending);
  }

  @Test
  public void stoppingTheResumingWatchRecordsStopped() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    startResume(1, 7, new Codes());
    idle();
    runService();
    assertNull(WhereaboutsTrackingAlwaysBridge.lastEnd());
    WhereaboutsTrackingAlwaysBridge.stop(1, 7);
    idle();
    assertEquals("stopped", new JSONObject(WhereaboutsTrackingAlwaysBridge.lastEnd()).getString("reason"));
    assertNull(ResumeStore.active(app));

    // A new watch clears it.
    startResume(2, 7, new Codes());
    idle();
    assertNull(WhereaboutsTrackingAlwaysBridge.lastEnd());
  }

  @Test
  public void removingTheTaskRecordsTaskRemoved() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    WhereaboutsTrackingAlwaysBridge.start(
        1, 7, "channel", "Channel", "t", null, null, 5, false, true, false, 3, 0, 5000, -1,
        0, 0, 0, 0, new Codes());
    idle();
    runService().onTaskRemoved(new Intent());
    assertEquals(
        "taskRemoved", new JSONObject(WhereaboutsTrackingAlwaysBridge.lastEnd()).getString("reason"));
  }

  private static void start(long id, long engine, boolean stopOnTaskRemoved, int accuracy) {
    WhereaboutsTrackingAlwaysBridge.start(
        id, engine, "channel", "Channel", "t", null, null, 5, false, stopOnTaskRemoved, false,
        accuracy, 0, 5000, -1, 0, 0, 0, 0, new Codes());
  }

  @Test
  public void removingTheTaskEndsTheTrackingAfterTheEngineEnded() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    start(1, 7, true, 3);
    idle();
    TrackingAlwaysService service = runService();
    WhereaboutsTrackingAlwaysBridge.detach(7);
    idle();
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
    service.onTaskRemoved(new Intent());
    assertFalse(WhereaboutsTrackingAlwaysBridge.isTracking());
    assertNull(ResumeStore.active(app));
    assertEquals(
        "taskRemoved", new JSONObject(WhereaboutsTrackingAlwaysBridge.lastEnd()).getString("reason"));
    assertTrue(shadowOf(service).isStoppedBySelf());
  }

  @Test
  public void withoutStopOnTaskRemovedTheTrackingGoesOn() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    start(1, 7, false, 3);
    idle();
    TrackingAlwaysService service = runService();
    WhereaboutsTrackingAlwaysBridge.detach(7);
    idle();
    service.onTaskRemoved(new Intent());
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
    assertNotNull(ResumeStore.active(app));
  }

  @Test
  public void theNewestSessionsSettingsAreStored() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    start(1, 7, true, 4);
    start(2, 8, true, 2);
    idle();
    assertEquals(2, ResumeStore.active(app).accuracy);
    // An update of the older session keeps the newest one's settings.
    WhereaboutsTrackingAlwaysBridge.update(1, 7, 0, 0, 5000, -1, 0, 0, 0, 0);
    idle();
    assertEquals(2, ResumeStore.active(app).accuracy);
    // The newest session's engine ends: the older session's settings, as
    // updated, are stored.
    WhereaboutsTrackingAlwaysBridge.detach(8);
    idle();
    assertEquals(0, ResumeStore.active(app).accuracy);
  }

  @Test
  public void stopAllRightAfterAStartForgetsItsSettings() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    Codes codes = new Codes();
    startResume(1, 7, codes);
    WhereaboutsTrackingAlwaysBridge.stopAll();
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STOPPED), codes.codes);
    assertNull(ResumeStore.active(app));
    assertEquals(
        "stopped", new JSONObject(WhereaboutsTrackingAlwaysBridge.lastEnd()).getString("reason"));
  }

  @Test
  public void aSessionThatGoesOnKeepsTheTrackingAfterTheTaskIsRemoved() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    start(1, 7, false, 3);
    start(2, 7, true, 3);
    idle();
    TrackingAlwaysService service = runService();
    // The engine ends before the task removal comes.
    WhereaboutsTrackingAlwaysBridge.detach(7);
    idle();
    assertFalse(ResumeStore.active(app).stopOnTaskRemoved);
    service.onTaskRemoved(new Intent());
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
  }

  @Test
  public void anEngineThatEndsWhileTheServiceStartsStillGoesOnAfterTheTaskIsRemoved() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    start(1, 7, false, 3);
    start(2, 7, true, 3);
    idle();
    WhereaboutsTrackingAlwaysBridge.detach(7);
    idle();
    assertFalse(ResumeStore.active(app).stopOnTaskRemoved);
    TrackingAlwaysService service = runService();
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
    service.onTaskRemoved(new Intent());
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
  }

  @Test
  public void aRefusedStartWithTheSameKeyKeepsTheRunningSession() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    Codes first = new Codes();
    startResume(1, -1, first);
    idle();
    runService();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), first.codes);
    shadowOf(app).denyPermissions(Manifest.permission.ACCESS_BACKGROUND_LOCATION);
    Codes second = new Codes();
    startResume(1, -1, second);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.BACKGROUND_PERMISSION_MISSING), second.codes);
    assertEquals(1, WhereaboutsTrackingAlwaysBridge.sessionCount());
    assertNotNull(ResumeStore.active(app));
  }

  @Test
  public void aRestartWithoutThePermissionRecordsIt() throws Exception {
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_FINE_LOCATION);
    ResumeStore.setActive(
        app,
        new TrackingConfig(
            3,
            0,
            5000,
            -1,
            0,
            new NotificationSpec(9, false, null, null, null, null, null),
            false));
    TrackingAlwaysService service =
        Robolectric.buildService(TrackingAlwaysService.class).create().startCommand(0, 1).get();
    assertTrue(shadowOf(service).isStoppedBySelf());
    assertEquals(
        "permissionMissing",
        new JSONObject(WhereaboutsTrackingAlwaysBridge.lastEnd()).getString("reason"));
    assertNull(ResumeStore.active(app));
  }

  @Test
  public void serviceChangesReachTheHandler() throws Exception {
    Events receiver = new Events();
    Delivery.addReceiver(1, 7, false, receiver);
    Delivery.enqueueServiceChange(app, false);
    Delivery.enqueueServiceChange(app, true);
    assertEquals(2, receiver.events.size());
    assertEquals("serviceDisabled", new JSONObject(receiver.events.get(0)).getString("type"));
    assertEquals("serviceEnabled", new JSONObject(receiver.events.get(1)).getString("type"));
  }

  @Test
  public void theTrackerFollowsTheLocationSetting() {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    startResume(1, 7, new Codes());
    idle();
    runService();
    Events receiver = new Events();
    Delivery.addReceiver(1, 99, false, receiver);
    WhereaboutsTrackingAlwaysBridge.onEngineGone(7);
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
    android.location.LocationManager manager =
        (android.location.LocationManager) app.getSystemService(Context.LOCATION_SERVICE);
    shadowOf(manager).setLocationEnabled(false);
    app.sendBroadcast(new Intent(android.location.LocationManager.PROVIDERS_CHANGED_ACTION));
    idle();
    assertTrue(
        receiver.events.stream().anyMatch(e -> e.contains("\"serviceDisabled\"")));
  }

  @Test
  public void deliveryKeepsAtMostTheLimit() {
    for (int i = 0; i < Delivery.LIMIT + 5; i++) Delivery.enqueue(app, location(35));
    assertEquals(Delivery.LIMIT, Delivery.queued());
  }

  private static void startWithFilter(long id, long engine) {
    WhereaboutsTrackingAlwaysBridge.start(
        id, engine, "channel", "Channel", "t", null, null, 5, false, true, false,
        3, 0, 5000, -1, 0, 50, 30_000_000L, 70, new Codes());
  }

  @Test
  public void theFilterIsStored() throws Exception {
    grantAlways();
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
    startWithFilter(1, 7);
    idle();
    TrackingConfig stored = ResumeStore.active(app);
    assertEquals(50, stored.maxAccuracy, 0);
    assertEquals(30_000_000L, stored.maxAgeMicros);
    assertEquals(70, stored.maxSpeed, 0);
    JSONObject filter = stored.filterJson();
    assertEquals(50, filter.getDouble("maxAccuracy"), 0);
    assertEquals(30_000_000L, filter.getLong("maxAge"));
    assertEquals(70, filter.getDouble("maxSpeed"), 0);
    TrackingConfig read = TrackingConfig.fromJson(stored.toJson());
    assertEquals(70, read.maxSpeed, 0);

    // An update changes the filter.
    WhereaboutsTrackingAlwaysBridge.update(1, 7, 3, 0, 5000, -1, 0, 0, 0, 20);
    idle();
    stored = ResumeStore.active(app);
    assertEquals(0, stored.maxAccuracy, 0);
    assertEquals(0, stored.maxAgeMicros);
    assertEquals(20, stored.maxSpeed, 0);
    filter = stored.filterJson();
    assertFalse(filter.has("maxAccuracy"));
    assertFalse(filter.has("maxAge"));
    assertEquals(20, filter.getDouble("maxSpeed"), 0);

    WhereaboutsTrackingAlwaysBridge.update(1, 7, 3, 0, 5000, -1, 0, 0, 0, 0);
    idle();
    assertNull(ResumeStore.active(app).filterJson());
  }

  @Test
  public void settingsStoredWithoutFilterReadAsNone() throws Exception {
    JSONObject json =
        new JSONObject(
            new TrackingConfig(
                    3,
                    0,
                    5000,
                    -1,
                    0,
                    new NotificationSpec(9, false, null, null, null, null, null),
                    false)
                .toJson());
    json.remove("maxAccuracy");
    json.remove("maxAge");
    json.remove("maxSpeed");
    TrackingConfig read = TrackingConfig.fromJson(json.toString());
    assertNull(read.filterJson());
  }

  @Test
  public void deliveryAddsTheFilterToThePositions() throws Exception {
    ResumeStore.setHandles(app, 11, 22);
    Events events = new Events();
    Delivery.addReceiver(1, 7, false, events);
    Delivery.enqueue(app, location(35.1), new JSONObject().put("maxSpeed", 20));
    Delivery.enqueue(app, location(35.2), null);
    assertEquals(2, events.events.size());
    JSONObject first = new JSONObject(events.events.get(0));
    assertEquals(20, first.getJSONObject("filter").getDouble("maxSpeed"), 0);
    assertTrue(first.has("received"));
    assertFalse(new JSONObject(events.events.get(1)).has("filter"));
  }

  @Test
  public void aLocationWithoutAccuracyIsDropped() {
    ResumeStore.setHandles(app, 11, 22);
    Events events = new Events();
    Delivery.addReceiver(1, 7, false, events);
    Location l = new Location("gps");
    l.setLatitude(35);
    l.setLongitude(139.76);
    l.setTime(1_700_000_000_000L);
    Delivery.enqueue(app, l);
    assertEquals(0, Delivery.queued());
    assertTrue(events.events.isEmpty());
  }
}
