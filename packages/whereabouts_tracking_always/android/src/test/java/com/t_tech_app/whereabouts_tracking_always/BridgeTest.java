package com.t_tech_app.whereabouts_tracking_always;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertNotNull;
import static org.junit.Assert.assertNull;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;
import static org.robolectric.Shadows.shadowOf;

import android.Manifest;
import android.app.Application;
import android.app.ForegroundServiceStartNotAllowedException;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Looper;
import java.util.ArrayList;
import java.util.List;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.android.controller.ServiceController;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowService;

@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class BridgeTest {
  private Application app;
  private NotificationManager notifications;

  /** Records the codes of a session. */
  static final class Codes implements WhereaboutsTrackingAlwaysBridge.Listener {
    final List<Integer> codes = new ArrayList<>();
    final List<String> messages = new ArrayList<>();

    @Override
    public void onEvent(int code, String message) {
      codes.add(code);
      messages.add(message);
    }
  }

  @Before
  public void setUp() {
    app = RuntimeEnvironment.getApplication();
    notifications = (NotificationManager) app.getSystemService(Context.NOTIFICATION_SERVICE);
    WhereaboutsTrackingAlwaysBridge.context = app;
    WhereaboutsTrackingAlwaysBridge.reset();
  }

  private static void idle() {
    shadowOf(Looper.getMainLooper()).idle();
  }

  /** Location at all times, and a handler: what every session needs. */
  private void grantLocation() {
    shadowOf(app)
        .grantPermissions(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_BACKGROUND_LOCATION);
    WhereaboutsTrackingAlwaysBridge.storeHandles(1, 2);
  }

  private static void start(long id, long engine, String title, int notificationId, Codes codes) {
    startSession(
        id, engine, "channel", "Channel", title, null, null, notificationId, false, true, codes);
  }

  /** A session with the default position settings. */
  private static void startSession(
      long id,
      long engine,
      String channelId,
      String channelName,
      String title,
      String text,
      String icon,
      int notificationId,
      boolean existing,
      boolean stopOnTaskRemoved,
      Codes codes) {
    WhereaboutsTrackingAlwaysBridge.start(
        id,
        engine,
        channelId,
        channelName,
        title,
        text,
        icon,
        notificationId,
        existing,
        stopOnTaskRemoved,
        false,
        3,
        0,
        5000,
        -1,
        0,
        0,
        0,
        0,
        codes);
  }

  /** Runs the start command of the service the bridge asked for. */
  private ServiceController<TrackingAlwaysService> runService() {
    Intent intent = shadowOf(app).getNextStartedService();
    assertNotNull("the bridge started no service", intent);
    assertEquals(TrackingAlwaysService.class.getName(), intent.getComponent().getClassName());
    ServiceController<TrackingAlwaysService> controller =
        Robolectric.buildService(TrackingAlwaysService.class, intent).create();
    controller.startCommand(0, 1);
    return controller;
  }

  @Test
  public void startWithoutPermissionFails() {
    Codes codes = new Codes();
    start(1, 7, "t", 5, codes);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.PERMISSION_MISSING), codes.codes);
    assertNull(shadowOf(app).getNextStartedService());
    assertEquals(0, WhereaboutsTrackingAlwaysBridge.sessionCount());
  }

  @Test
  public void coarseLocationIsEnough() {
    shadowOf(app).grantPermissions(Manifest.permission.ACCESS_COARSE_LOCATION);
    assertTrue(WhereaboutsTrackingAlwaysBridge.hasLocationPermission(app));
  }

  @Test
  public void startPromotesTheServiceWithTheNotification() {
    grantLocation();
    Codes codes = new Codes();
    start(1, 7, "Recording", 5, codes);
    idle();
    assertTrue("answered before the service started", codes.codes.isEmpty());
    TrackingAlwaysService service = runService().get();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), codes.codes);
    ShadowService shadow = shadowOf(service);
    assertEquals(5, shadow.getLastForegroundNotificationId());
    Notification n = shadow.getLastForegroundNotification();
    assertEquals("Recording", n.extras.getString(Notification.EXTRA_TITLE));
    assertEquals("channel", n.getChannelId());
    NotificationChannel channel = notifications.getNotificationChannel("channel");
    assertEquals("Channel", channel.getName().toString());
    assertEquals(NotificationManager.IMPORTANCE_LOW, channel.getImportance());
    assertSame(service, WhereaboutsTrackingAlwaysBridge.service());
  }

  @Test
  public void anExistingChannelIsKept() {
    grantLocation();
    notifications.createNotificationChannel(
        new NotificationChannel("channel", "Mine", NotificationManager.IMPORTANCE_DEFAULT));
    start(1, 7, "t", 5, new Codes());
    idle();
    runService();
    assertEquals("Mine", notifications.getNotificationChannel("channel").getName().toString());
  }

  @Test
  public void theTitleDefaultsToTheAppName() {
    grantLocation();
    startSession(
        1, 7, "channel", "Channel", null, "text", null, 5, false, true, new Codes());
    idle();
    Notification n = shadowOf(runService().get()).getLastForegroundNotification();
    assertEquals(
        app.getPackageManager().getApplicationLabel(app.getApplicationInfo()).toString(),
        n.extras.getCharSequence(Notification.EXTRA_TITLE).toString());
    assertEquals("text", n.extras.getCharSequence(Notification.EXTRA_TEXT).toString());
  }

  @Test
  public void stoppingTheLastSessionRemovesTheNotification() {
    grantLocation();
    Codes codes = new Codes();
    start(1, 7, "t", 5, codes);
    idle();
    TrackingAlwaysService service = runService().get();
    WhereaboutsTrackingAlwaysBridge.stop(1, 7);
    idle();
    ShadowService shadow = shadowOf(service);
    assertTrue(shadow.isForegroundStopped());
    assertTrue(shadow.getNotificationShouldRemoved());
    assertTrue(shadow.isStoppedBySelf());
    assertNull(WhereaboutsTrackingAlwaysBridge.service());
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), codes.codes);
  }

  @Test
  public void aSessionStoppedWhileTheServiceStartsStopsIt() {
    grantLocation();
    Codes codes = new Codes();
    start(1, 7, "t", 5, codes);
    idle();
    WhereaboutsTrackingAlwaysBridge.stop(1, 7);
    idle();
    TrackingAlwaysService service = runService().get();
    assertTrue(codes.codes.isEmpty());
    assertTrue(shadowOf(service).isStoppedBySelf());
    assertEquals(0, shadowOf(service).getLastForegroundNotificationId());
  }

  @Test
  public void aSecondSessionStartsAtOnceAndTakesOverTheNotification() {
    grantLocation();
    Codes first = new Codes();
    Codes second = new Codes();
    start(1, 7, "first", 5, first);
    idle();
    TrackingAlwaysService service = runService().get();
    start(2, 7, "second", 6, second);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), second.codes);
    assertNull("no second start", shadowOf(app).getNextStartedService());
    assertEquals(5, shadowOf(service).getLastForegroundNotificationId());

    WhereaboutsTrackingAlwaysBridge.stop(1, 7);
    idle();
    assertEquals(6, shadowOf(service).getLastForegroundNotificationId());
    assertEquals(
        "second",
        shadowOf(service).getLastForegroundNotification().extras.getString(Notification.EXTRA_TITLE));
    assertFalse(shadowOf(service).isStoppedBySelf());
    assertEquals(1, WhereaboutsTrackingAlwaysBridge.sessionCount());
  }

  @Test
  public void updateNotificationShowsTheNewText() {
    grantLocation();
    start(1, 7, "t", 5, new Codes());
    idle();
    runService();
    WhereaboutsTrackingAlwaysBridge.updateNotification(
        1, 7, "channel", "Channel", "t", "12 positions", null, 5, false);
    idle();
    Notification shown = shadowOf(notifications).getNotification(5);
    assertEquals("12 positions", shown.extras.getCharSequence(Notification.EXTRA_TEXT).toString());
  }

  @Test
  public void anExistingNotificationMustBeShown() {
    grantLocation();
    Codes codes = new Codes();
    startSession(1, 7, null, null, null, null, null, 42, true, true, codes);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.NOTIFICATION_NOT_FOUND), codes.codes);
  }

  @Test
  public void anExistingNotificationBecomesTheServicesOne() {
    grantLocation();
    notifications.createNotificationChannel(
        new NotificationChannel("live", "Live", NotificationManager.IMPORTANCE_DEFAULT));
    Notification live =
        new Notification.Builder(app, "live")
            .setContentTitle("Live")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .build();
    notifications.notify(42, live);
    Codes codes = new Codes();
    startSession(1, 7, null, null, null, null, null, 42, true, true, codes);
    idle();
    TrackingAlwaysService service = runService().get();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), codes.codes);
    assertEquals(42, shadowOf(service).getLastForegroundNotificationId());
    assertEquals(
        "Live",
        shadowOf(service).getLastForegroundNotification().extras.getString(Notification.EXTRA_TITLE));
  }

  @Test
  public void aTaggedNotificationIsNotUsed() {
    grantLocation();
    notifications.notify(
        "tag",
        42,
        new Notification.Builder(app, "x").setSmallIcon(android.R.drawable.ic_menu_mylocation).build());
    Codes codes = new Codes();
    startSession(1, 7, null, null, null, null, null, 42, true, true, codes);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.NOTIFICATION_NOT_FOUND), codes.codes);
  }

  @Test
  public void aMissingExistingNotificationEndsAWatchThatDoesNotShowIt() {
    grantLocation();
    Codes first = new Codes();
    Codes second = new Codes();
    start(1, 7, "first", 5, first);
    start(2, 7, "second", 6, second);
    idle();
    runService();
    WhereaboutsTrackingAlwaysBridge.updateNotification(2, 7, null, null, null, null, null, 42, true);
    idle();
    assertEquals(
        List.of(WhereaboutsTrackingAlwaysBridge.STARTED, WhereaboutsTrackingAlwaysBridge.NOTIFICATION_NOT_FOUND),
        second.codes);
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), first.codes);
    assertEquals(1, WhereaboutsTrackingAlwaysBridge.sessionCount());
  }

  @Test
  public void leavingTheAppsOwnNotificationKeepsIt() {
    grantLocation();
    Notification own =
        new Notification.Builder(app, "x")
            .setContentTitle("Own")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .build();
    notifications.notify(42, own);
    startSession(1, 7, null, null, null, null, null, 42, true, true, new Codes());
    idle();
    TrackingAlwaysService service = runService().get();
    WhereaboutsTrackingAlwaysBridge.updateNotification(
        1, 7, "channel", "Channel", "mine", null, null, 5, false);
    idle();
    assertEquals(5, shadowOf(service).getLastForegroundNotificationId());
    assertNotNull("the app's notification stays", shadowOf(notifications).getNotification(42));
  }

  @Test
  public void leavingThePackagesNotificationRemovesIt() {
    grantLocation();
    start(1, 7, "first", 5, new Codes());
    idle();
    TrackingAlwaysService service = runService().get();
    WhereaboutsTrackingAlwaysBridge.updateNotification(
        1, 7, "channel", "Channel", "moved", null, null, 6, false);
    idle();
    assertEquals(6, shadowOf(service).getLastForegroundNotificationId());
    assertNull(shadowOf(notifications).getNotification(5));
  }

  @Test
  public void removingTheTaskEndsTheSessionsThatAskForIt() {
    grantLocation();
    Codes stops = new Codes();
    Codes stays = new Codes();
    start(1, 7, "t", 5, stops);
    startSession(
        2, 7, "channel", "Channel", "u", null, null, 6, false, false, stays);
    idle();
    TrackingAlwaysService service = runService().get();
    service.onTaskRemoved(new Intent());
    assertEquals(
        List.of(WhereaboutsTrackingAlwaysBridge.STARTED, WhereaboutsTrackingAlwaysBridge.TASK_REMOVED),
        stops.codes);
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), stays.codes);
    assertEquals(6, shadowOf(service).getLastForegroundNotificationId());
    assertFalse(shadowOf(service).isStoppedBySelf());
  }

  @Test
  public void removingTheTaskStopsTheServiceWithTheLastSession() {
    grantLocation();
    start(1, 7, "t", 5, new Codes());
    idle();
    TrackingAlwaysService service = runService().get();
    service.onTaskRemoved(new Intent());
    assertTrue(shadowOf(service).isStoppedBySelf());
    assertEquals(0, WhereaboutsTrackingAlwaysBridge.sessionCount());
  }

  @Test
  public void theSystemStoppingTheServiceEndsTheSessions() {
    grantLocation();
    Codes codes = new Codes();
    start(1, 7, "t", 5, codes);
    idle();
    runService().destroy();
    assertEquals(
        List.of(WhereaboutsTrackingAlwaysBridge.STARTED, WhereaboutsTrackingAlwaysBridge.STOPPED_BY_SYSTEM),
        codes.codes);
    assertNull(WhereaboutsTrackingAlwaysBridge.service());
    assertEquals(0, WhereaboutsTrackingAlwaysBridge.sessionCount());
  }

  @Test
  public void finishingTheServiceSendsNothing() {
    grantLocation();
    Codes codes = new Codes();
    start(1, 7, "t", 5, codes);
    idle();
    ServiceController<TrackingAlwaysService> controller = runService();
    WhereaboutsTrackingAlwaysBridge.stop(1, 7);
    idle();
    controller.destroy();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), codes.codes);
  }

  @Test
  public void anEngineGoingAwayEndsOnlyItsSessionsAndTheTrackingGoesOn() {
    grantLocation();
    Codes mine = new Codes();
    Codes other = new Codes();
    start(1, 7, "mine", 5, mine);
    start(1, 8, "other", 6, other);
    idle();
    TrackingAlwaysService service = runService().get();
    WhereaboutsTrackingAlwaysBridge.onEngineGone(7);
    assertEquals(1, WhereaboutsTrackingAlwaysBridge.sessionCount());
    assertEquals(6, shadowOf(service).getLastForegroundNotificationId());
    // The last engine is gone: the tracking goes on without it.
    WhereaboutsTrackingAlwaysBridge.detach(8);
    idle();
    assertEquals(0, WhereaboutsTrackingAlwaysBridge.sessionCount());
    assertTrue(WhereaboutsTrackingAlwaysBridge.isTracking());
    assertFalse(shadowOf(service).isStoppedBySelf());
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), mine.codes);
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.STARTED), other.codes);
  }

  @Test
  public void aSessionWithTheSameKeyIsReplaced() {
    grantLocation();
    Codes old = new Codes();
    Codes replacement = new Codes();
    start(1, -1, "old", 5, old);
    start(1, -1, "new", 5, replacement);
    idle();
    TrackingAlwaysService service = runService().get();
    assertEquals(1, WhereaboutsTrackingAlwaysBridge.sessionCount());
    assertEquals(
        "new",
        shadowOf(service).getLastForegroundNotification().extras.getString(Notification.EXTRA_TITLE));
    assertTrue(old.codes.isEmpty());
  }

  @Test
  public void withoutContextTheStartFails() {
    WhereaboutsTrackingAlwaysBridge.context = null;
    Codes codes = new Codes();
    start(1, 7, "t", 5, codes);
    idle();
    assertEquals(List.of(WhereaboutsTrackingAlwaysBridge.SERVICE_FAILED), codes.codes);
  }

  @Test
  public void failuresOfStartForegroundAreTold() {
    assertEquals(
        WhereaboutsTrackingAlwaysBridge.NOT_IN_FOREGROUND,
        WhereaboutsTrackingAlwaysBridge.failureCode(
            app, new ForegroundServiceStartNotAllowedException("background")));
    assertEquals(
        WhereaboutsTrackingAlwaysBridge.PERMISSION_MISSING,
        WhereaboutsTrackingAlwaysBridge.failureCode(app, new SecurityException("no permission")));
    grantLocation();
    assertEquals(
        WhereaboutsTrackingAlwaysBridge.NOT_IN_FOREGROUND,
        WhereaboutsTrackingAlwaysBridge.failureCode(app, new SecurityException("while in use")));
    assertEquals(
        WhereaboutsTrackingAlwaysBridge.SERVICE_FAILED,
        WhereaboutsTrackingAlwaysBridge.failureCode(app, new IllegalArgumentException("type")));
  }
}
