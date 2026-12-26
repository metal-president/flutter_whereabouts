package com.t_tech_app.whereabouts_geofence;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertFalse;
import static org.junit.Assert.assertSame;
import static org.junit.Assert.assertTrue;
import static org.robolectric.Shadows.shadowOf;

import android.Manifest;
import android.app.Application;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.location.Location;
import android.location.LocationManager;
import android.os.Build;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import com.google.android.gms.common.internal.safeparcel.SafeParcelable;
import com.google.android.gms.common.internal.safeparcel.SafeParcelableSerializer;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.Geofence;
import com.google.android.gms.location.GeofencingClient;
import com.google.android.gms.location.GeofencingRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.tasks.Task;
import com.google.android.gms.tasks.TaskCompletionSource;
import com.google.android.gms.tasks.Tasks;
import java.lang.reflect.Proxy;
import java.time.Duration;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.json.JSONObject;
import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

/** Geofences added again, with the clients of Google Play services replaced. */
@RunWith(RobolectricTestRunner.class)
@Config(sdk = Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
public class AddAgainTest {
  private Context context;
  private GeofenceStore store;

  /**
   * The registrations asked for: the id with its initial triggers, "a", "a:enter,dwell"; "-id" and
   * "-all" for removals.
   */
  private final List<String> log = new ArrayList<>();

  /** What the system has registered. */
  private final Map<String, Geofence> system = new LinkedHashMap<>();

  /** Registering these fails. */
  private final Set<String> refused = new HashSet<>();

  /** While set, registrations wait for {@link #answer}. */
  private boolean slow;

  private final List<Runnable> unanswered = new ArrayList<>();

  /** The last known position. */
  private Location position;

  /** The position asked for by an exit check. */
  private TaskCompletionSource<Location> fix;

  @Before
  public void setUp() {
    Application app = RuntimeEnvironment.getApplication();
    context = app;
    context.getSharedPreferences(GeofenceStore.NAME, Context.MODE_PRIVATE).edit().clear().commit();
    store = new GeofenceStore(context);
    shadowOf(app)
        .grantPermissions(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
            Manifest.permission.ACCESS_BACKGROUND_LOCATION);
    LocationManager lm = context.getSystemService(LocationManager.class);
    shadowOf(lm).setLocationEnabled(true);
    shadowOf(lm).setProviderEnabled(LocationManager.NETWORK_PROVIDER, true);
    GeofencingClient geofencing = client(GeofencingClient.class, this::geofencing);
    GeofenceBackend.geofencing = c -> geofencing;
    FusedLocationProviderClient positions =
        client(
            FusedLocationProviderClient.class,
            (name, args) -> {
              if (name.equals("getLastLocation")) return Tasks.forResult(position);
              if (!name.equals("getCurrentLocation")) throw new AssertionError(name);
              fix = new TaskCompletionSource<>();
              return fix.getTask();
            });
    GeofenceBackend.positions = c -> positions;
  }

  @After
  public void tearDown() {
    // Forgets what the backend knows about the geofences.
    slow = false;
    refused.clear();
    Serial.reset();
    GeofenceBackend.removeAll(context, (code, fields) -> {});
    idle();
    Serial.reset();
    GeofenceBackend.geofencing = LocationServices::getGeofencingClient;
    GeofenceBackend.positions = LocationServices::getFusedLocationProviderClient;
  }

  private interface Calls {
    Object call(String name, Object[] args);
  }

  private static <T> T client(Class<T> type, Calls calls) {
    return type.cast(
        Proxy.newProxyInstance(
            type.getClassLoader(),
            new Class<?>[] {type},
            (proxy, method, args) -> calls.call(method.getName(), args)));
  }

  private Task<Void> geofencing(String name, Object[] args) {
    if (name.equals("removeGeofences")) {
      if (args[0] instanceof List<?> ids) {
        for (Object id : ids) {
          log.add("-" + id);
          system.remove((String) id);
        }
      } else {
        log.add("-all");
        system.clear();
      }
      return Tasks.forResult(null);
    }
    if (!name.equals("addGeofences")) throw new AssertionError(name);
    GeofencingRequest request = (GeofencingRequest) args[0];
    int trigger = request.getInitialTrigger();
    List<String> triggers = new ArrayList<>();
    if ((trigger & GeofencingRequest.INITIAL_TRIGGER_ENTER) != 0) triggers.add("enter");
    if ((trigger & GeofencingRequest.INITIAL_TRIGGER_EXIT) != 0) triggers.add("exit");
    if ((trigger & GeofencingRequest.INITIAL_TRIGGER_DWELL) != 0) triggers.add("dwell");
    for (Geofence g : request.getGeofences()) {
      log.add(g.getRequestId() + (trigger == 0 ? "" : ":" + String.join(",", triggers)));
    }
    TaskCompletionSource<Void> source = new TaskCompletionSource<>();
    Runnable answer =
        () -> {
          for (Geofence g : request.getGeofences()) {
            if (refused.contains(g.getRequestId())) {
              source.setException(new IllegalStateException("refused"));
              return;
            }
          }
          for (Geofence g : request.getGeofences()) system.put(g.getRequestId(), g);
          source.setResult(null);
        };
    if (slow) {
      unanswered.add(answer);
    } else {
      answer.run();
    }
    return source.getTask();
  }

  private void answer() {
    List<Runnable> waiting = new ArrayList<>(unanswered);
    unanswered.clear();
    for (Runnable r : waiting) r.run();
    idle();
  }

  private static void idle() {
    shadowOf(Looper.getMainLooper()).idle();
  }

  private static JSONObject json(String id) throws Exception {
    return new JSONObject()
        .put("id", id)
        .put("latitude", 35.0)
        .put("longitude", 139.0)
        .put("radius", 200.0)
        .put("enter", true)
        .put("exit", true)
        .put("initialTrigger", true)
        .put("exitCheck", new JSONObject().put("margin", 0));
  }

  private static GeofenceSpec spec(String id) throws Exception {
    return GeofenceSpec.parse(json(id));
  }

  private static GeofenceSpec larger(String id) throws Exception {
    return GeofenceSpec.parse(json(id).put("radius", 300.0));
  }

  /** Adds {@code specs}; the list gets the result once it is there. */
  private List<Integer> add(GeofenceSpec... specs) {
    List<Integer> result = new ArrayList<>();
    GeofenceBackend.add(context, List.of(specs), (code, fields) -> result.add(code));
    idle();
    return result;
  }

  private static final List<Integer> OK = List.of(WhereaboutsGeofenceBridge.OK);
  private static final List<Integer> FAILED = List.of(WhereaboutsGeofenceBridge.FAILED);

  /** A position {@code north} meters north of the geofences' center. */
  private static Location at(double north, float accuracy) {
    Location l = new Location("test");
    l.setLatitude(35.0 + north / 111_000);
    l.setLongitude(139.0);
    l.setAccuracy(accuracy);
    l.setTime(1);
    return l;
  }

  /** The system reports a transition; the list gets the events passed on. */
  private List<String> transition(int transition, Location location, String... ids) {
    List<String> events = new ArrayList<>();
    GeofenceBackend.handle(
        context,
        intent(transition, location, ids),
        Delivery.hold(() -> {}),
        list -> {
          for (JSONObject e : list) events.add(e.optString("id") + ":" + e.optString("transition"));
        });
    idle();
    return events;
  }

  private Intent intent(int transition, Location location, String... ids) {
    ArrayList<byte[]> geofences = new ArrayList<>();
    for (String id : ids) {
      geofences.add(SafeParcelableSerializer.serializeToBytes((SafeParcelable) system.get(id)));
    }
    return new Intent()
        .putExtra("com.google.android.location.intent.extra.transition", transition)
        .putExtra("com.google.android.location.intent.extra.geofence_list", geofences)
        .putExtra("com.google.android.location.intent.extra.triggering_location", location);
  }

  private List<String> enter(String id) {
    return transition(Geofence.GEOFENCE_TRANSITION_ENTER, at(0, 5), id);
  }

  private List<String> exit(String... ids) {
    return transition(Geofence.GEOFENCE_TRANSITION_EXIT, at(1000, 5), ids);
  }

  private List<String> dwell(String id) {
    return transition(Geofence.GEOFENCE_TRANSITION_DWELL, at(0, 5), id);
  }

  private static void sleep(long millis) {
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis));
  }

  /** Long enough for the next add to register the same content again. */
  private static void later() {
    sleep(GeofenceBackend.AS_IS_MILLIS);
  }

  /** An exit that must be checked: the position is too inaccurate. */
  private List<String> uncertainExit(String id) {
    return transition(Geofence.GEOFENCE_TRANSITION_EXIT, at(250, 500), id);
  }

  private void fix(Location location) {
    fix.setResult(location);
    idle();
  }

  @Test
  public void addedAgainInsideTheEnterIsReportedOnce() throws Exception {
    assertEquals(OK, add(spec("a")));
    assertEquals(List.of("a:enter"), enter("a"));
    later();
    assertEquals(OK, add(spec("a")));
    // Only an exit the system has not noticed yet is asked for.
    assertEquals(List.of("a:enter,dwell", "a:exit"), log);
  }

  @Test
  public void addedAgainManyTimesItIsRegisteredOnce() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    // Each registration would report the exit once more.
    for (int i = 0; i < 5; i++) assertEquals(OK, add(spec("a")));
    assertEquals(List.of("a:enter,dwell", "a:exit"), log);
  }

  @Test
  public void addedAgainBeforeTheEnterItIsStillReportedOnce() throws Exception {
    add(spec("a"));
    later();
    add(spec("a"));
    // The system may have lost the first one: asked for again.
    assertEquals(List.of("a:enter,dwell", "a:enter,dwell"), log);
    assertEquals(List.of("a:enter"), enter("a"));
    assertEquals(List.of(), enter("a"));
    assertEquals(List.of("a:exit"), exit("a"));
    assertEquals(List.of("a:enter"), enter("a"));
  }

  @Test
  public void aLaterEnterWithoutAnExitIsReported() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    // The system missed the exit, for example with location off.
    sleep(GeofenceBackend.TWICE_MILLIS);
    assertEquals(List.of("a:enter"), enter("a"));
  }

  @Test
  public void withoutEntersALaterExitIsReported() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("enter", false));
    add(spec);
    assertEquals(List.of(), enter("a"));
    assertEquals(List.of("a:exit"), exit("a"));
    add(spec);
    // Inside again is not reported, but known.
    assertEquals(List.of(), enter("a"));
    assertEquals(List.of("a:exit"), exit("a"));
  }

  @Test
  public void withoutExitsALaterEnterIsReported() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("exit", false));
    add(spec);
    assertEquals(List.of("a:enter"), enter("a"));
    // The exit is not reported, but known.
    assertEquals(List.of(), exit("a"));
    log.clear();
    add(spec);
    assertEquals(List.of("a:enter,dwell"), log);
    assertEquals(List.of("a:enter"), enter("a"));
  }

  @Test
  public void addedAgainTheExitIsReportedOnce() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    // From the registration before, and the initial one of the last.
    assertEquals(List.of("a:exit"), exit("a"));
    assertEquals(List.of(), exit("a"));
    assertEquals(List.of(), exit("a"));
  }

  @Test
  public void exitsReportedTogetherAreKnownToTheNextAdd() throws Exception {
    GeofenceSpec a = GeofenceSpec.parse(json("a").put("exitCheck", null));
    GeofenceSpec b = GeofenceSpec.parse(json("b").put("exit", false));
    add(a, b);
    enter("a");
    enter("b");
    assertEquals(List.of("a:exit"), exit("a", "b"));
    log.clear();
    add(a, b);
    assertEquals(List.of("a:enter,dwell", "b:enter,dwell"), log);
  }

  @Test
  public void addedAgainAnExitIsCheckedOnce() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    List<String> first = uncertainExit("a");
    TaskCompletionSource<Location> check = fix;
    List<String> second = uncertainExit("a");
    assertSame(check, fix);
    fix(at(1000, 5));
    assertEquals(List.of("a:exit"), first);
    assertEquals(List.of(), second);
  }

  @Test
  public void aSurelyOutsideExitSettlesTheCheckThatRuns() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    List<String> first = uncertainExit("a");
    assertEquals(List.of("a:exit"), exit("a"));
    // The check ends without having seen the device outside.
    fix(at(0, 5));
    assertEquals(List.of(), first);
    assertEquals(Set.of(), store.heldExits());
    assertEquals(List.of("a:enter"), enter("a"));
  }

  @Test
  public void aSettledCheckDoesNotCountForTheNextOne() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    List<String> first = uncertainExit("a");
    TaskCompletionSource<Location> firstFix = fix;
    assertEquals(List.of("a:exit"), exit("a"));
    enter("a");
    List<String> second = uncertainExit("a");
    firstFix.setResult(at(1000, 5));
    idle();
    fix(at(1000, 5));
    assertEquals(List.of(), first);
    assertEquals(List.of("a:exit"), second);
  }

  @Test
  public void outsideWithoutInitialTriggerTheNextEnterIsNotLost() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("initialTrigger", false));
    add(spec);
    exit("a");
    log.clear();
    // Perhaps inside again already.
    add(spec);
    assertEquals(List.of("a:enter,dwell"), log);
  }

  @Test
  public void aDwellTimeThatStartedBeforeTheAnswerGoesOn() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("dwellMillis", 600_000));
    slow = true;
    add(spec);
    // The initial enter comes before the answer to the add.
    for (Runnable r : unanswered) r.run();
    unanswered.clear();
    assertEquals(List.of("a:enter"), enter("a"));
    slow = false;
    later();
    later();
    add(spec);
    assertEquals(List.of("a:enter,dwell"), log);
  }

  @Test
  public void afterARestartOfTheDeviceNothingCountsAsReceivedTwice() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    ContentResolver resolver = context.getContentResolver();
    int boots = Settings.Global.getInt(resolver, Settings.Global.BOOT_COUNT, 0);
    Settings.Global.putInt(resolver, Settings.Global.BOOT_COUNT, boots + 1);
    assertEquals(List.of("a:enter"), enter("a"));
  }

  @Test
  public void aFailedAddDoesNotKeepWhatCameForAnotherRegion() throws Exception {
    add(spec("a"));
    slow = true;
    refused.add("c");
    add(GeofenceSpec.parse(json("a").put("latitude", 36)), spec("c"));
    enter("a");
    slow = false;
    answer();
    assertEquals(Map.of(), store.lastTransitions());
  }

  @Test
  public void withoutInitialTriggerNothingIsAskedFor() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("initialTrigger", false));
    add(spec);
    later();
    add(spec);
    // As after the first start of a version that stores the last transitions:
    // none is known.
    store.markStale();
    later();
    add(spec);
    assertEquals(List.of("a", "a", "-all", "a"), log);
  }

  @Test
  public void aTransitionTheAppDoesNotWantStartsNoBackgroundIsolate() throws Exception {
    DeliveryTest.FakeBackground background = new DeliveryTest.FakeBackground();
    Delivery.reset();
    Delivery.background = background;
    store.putHandles(1, 2);
    try {
      add(GeofenceSpec.parse(json("a").put("enter", false)));
      receive(Geofence.GEOFENCE_TRANSITION_ENTER, at(0, 5), "a");
      assertEquals(0, background.starts);
      assertEquals(List.of(), store.events());
      assertEquals(Map.of("a", "enter"), store.lastTransitions());
      receive(Geofence.GEOFENCE_TRANSITION_EXIT, at(1000, 5), "a");
      assertEquals(1, background.starts);
      assertEquals(1, store.events().size());
    } finally {
      Delivery.reset();
    }
  }

  /** The system sends the broadcast of a transition. */
  private void receive(int transition, Location location, String id) {
    context.sendBroadcast(
        intent(transition, location, id).setClass(context, GeofenceReceiver.class));
    idle();
  }

  @Test
  public void afterAnEarlyExitTheNextTransitionsCome() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("exitCheck", JSONObject.NULL));
    add(spec);
    enter("a");
    later();
    add(spec);
    assertEquals(List.of("a:enter,dwell", "a:exit"), log);
    // Just past the border, asked for by the add.
    assertEquals(List.of("a:exit"), transition(Geofence.GEOFENCE_TRANSITION_EXIT, at(205, 20), "a"));
    assertEquals(List.of("a:enter"), enter("a"));
    assertEquals(List.of("a:exit"), exit("a"));
  }

  @Test
  public void theDwellTimeGoesOn() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("dwellMillis", 60_000));
    add(spec);
    later();
    enter("a");
    later();
    add(spec);
    // Not registered again: that would start the time again.
    assertEquals(List.of("a:enter,dwell"), log);
    assertEquals(List.of("a:dwell"), dwell("a"));
    later();
    add(spec);
    assertEquals(List.of("a:enter,dwell", "a:exit"), log);
  }

  @Test
  public void aDwellThatDidNotComeInTimeIsAskedForAgain() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("dwellMillis", 60_000));
    add(spec);
    enter("a");
    sleep(60_000);
    later();
    add(spec);
    assertEquals(List.of("a:enter,dwell", "a:exit,dwell"), log);
    // Runs again.
    later();
    add(spec);
    assertEquals(List.of("a:enter,dwell", "a:exit,dwell"), log);
  }

  @Test
  public void aSecondDwellOfADwellOnlyGeofenceGoesOn() throws Exception {
    GeofenceSpec spec =
        GeofenceSpec.parse(
            json("a")
                .put("enter", false)
                .put("exit", false)
                .put("initialTrigger", false)
                .put("dwellMillis", 60_000));
    add(spec);
    assertEquals(List.of(), enter("a"));
    assertEquals(List.of("a:dwell"), dwell("a"));
    assertEquals(List.of(), exit("a"));
    assertEquals(List.of(), enter("a"));
    log.clear();
    later();
    add(spec);
    assertEquals(List.of(), log);
    assertEquals(List.of("a:dwell"), dwell("a"));
  }

  @Test
  public void locationTurnedOffAndOnItIsRegisteredAgain() throws Exception {
    WhereaboutsGeofenceBridge.context = null;
    WhereaboutsGeofenceBridge.init(context);
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("dwellMillis", 3_600_000));
    add(spec);
    enter("a");
    // The system drops it without telling the app.
    system.clear();
    context.sendBroadcast(new Intent(LocationManager.PROVIDERS_CHANGED_ACTION));
    idle();
    add(spec);
    assertEquals(Set.of("a"), system.keySet());
    assertEquals(List.of("a:enter,dwell", "a:exit,dwell"), log);
  }

  @Test
  public void aDwellTimeTheAppStartEndedIsStartedAgain() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("dwellMillis", 60_000));
    add(spec);
    enter("a");
    // As with the next app start: registered without an initial trigger.
    store.markStale();
    add(spec("b"));
    log.clear();
    add(spec);
    assertEquals(List.of("a:exit,dwell"), log);
    add(spec);
    assertEquals(List.of("a:exit,dwell"), log);
  }

  @Test
  public void otherContentReplaces() throws Exception {
    add(spec("a"));
    add(larger("a"));
    assertEquals(List.of("a:enter,dwell", "a:enter,dwell"), log);
    assertEquals(300, store.geofences().get("a").radius, 0);
  }

  @Test
  public void removedAndAddedIsNew() throws Exception {
    add(spec("a"));
    GeofenceBackend.remove(context, List.of("a"), (code, fields) -> {});
    idle();
    log.clear();
    add(spec("a"));
    // (Tests have no Google Play services: the removal is left to the add.)
    assertEquals(List.of("-all", "a:enter,dwell"), log);
  }

  @Test
  public void anExitCheckGoesOnWhenAddedAgain() throws Exception {
    add(spec("a"));
    List<String> events = uncertainExit("a");
    assertEquals(OK, add(spec("a")));
    assertEquals(List.of(), events);
    fix(at(1000, 5));
    assertEquals(List.of("a:exit"), events);
  }

  @Test
  public void anExitCheckDoesNotCountForAReplacedGeofence() throws Exception {
    add(spec("a"));
    List<String> events = uncertainExit("a");
    add(larger("a"));
    fix(at(1000, 5));
    assertEquals(List.of(), events);
  }

  @Test
  public void anExitCheckOfTheReplacedOneDoesNotStopTheEnter() throws Exception {
    add(spec("a"));
    uncertainExit("a");
    add(larger("a"));
    log.clear();
    GeofenceBackend.locationChanged();
    add(larger("a"));
    assertEquals(List.of("a:enter,dwell"), log);
  }

  @Test
  public void aTransitionDuringAFailedAddIsReportedOnce() throws Exception {
    add(spec("a"));
    enter("a");
    slow = true;
    refused.add("c");
    add(larger("a"), spec("c"));
    assertEquals(List.of("a:exit"), exit("a"));
    slow = false;
    answer();
    log.clear();
    add(spec("a"));
    assertEquals(List.of("a:enter,dwell"), log);
  }

  @Test
  public void anExitCheckedWhileAddedAgainIsHeldBack() throws Exception {
    add(spec("a"));
    uncertainExit("a");
    add(spec("a"));
    fix(at(0, 5));
    assertEquals(Set.of("a"), store.heldExits());
  }

  @Test
  public void anExitHeldBackStaysHeldBack() throws Exception {
    add(spec("a"));
    uncertainExit("a");
    fix(at(0, 5));
    assertEquals(OK, add(spec("a")));
    assertEquals(Set.of("a"), store.heldExits());
    // Still inside: no second enter.
    assertEquals(List.of(), enter("a"));
    assertEquals(List.of("a:exit"), exit("a"));
  }

  @Test
  public void anEnterThatWasMissedComesWhenAddedAgain() throws Exception {
    add(spec("a"));
    exit("a");
    // The system missed the enter.
    uncertainExit("a");
    fix(at(0, 5));
    later();
    log.clear();
    add(spec("a"));
    assertEquals(List.of("a:enter,dwell"), log);
    assertEquals(List.of("a:enter"), enter("a"));
    assertEquals(List.of("a:exit"), exit("a"));
  }

  @Test
  public void anEnterAfterAnExitHeldBackEndsItWhenAddedAgain() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    uncertainExit("a");
    fix(at(0, 5));
    assertEquals(List.of(), enter("a"));
    assertEquals(Set.of(), store.heldExits());
  }

  @Test
  public void aDwellIsNotAskedForAgainAfterAnExitHeldBack() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("dwellMillis", 1000));
    add(spec);
    enter("a");
    dwell("a");
    uncertainExit("a");
    fix(at(0, 5));
    log.clear();
    add(spec);
    assertEquals(List.of("a:exit"), log);
  }

  @Test
  public void aFailedAddDoesNotHoldBackAnExitThatEnded() throws Exception {
    add(spec("a"));
    uncertainExit("a");
    fix(at(0, 5));
    slow = true;
    refused.add("c");
    List<Integer> result = add(spec("c"));
    enter("a");
    slow = false;
    answer();
    assertEquals(FAILED, result);
    assertEquals(Set.of(), store.heldExits());
  }

  @Test
  public void backInsideDuringTheExitCheckNothingIsReported() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    List<String> events = uncertainExit("a");
    assertEquals(List.of(), enter("a"));
    // No position comes in time: would be reported otherwise.
    fix(null);
    assertEquals(List.of(), events);
    assertEquals(List.of("a:exit"), exit("a"));
  }

  @Test
  public void anEnterDuringACheckAfterAnExitIsReported() throws Exception {
    add(spec("a"));
    enter("a");
    assertEquals(List.of("a:exit"), exit("a"));
    // It came inside while it was not registered; then an uncertain exit.
    sleep(6 * 60 * 1000);
    List<String> events = uncertainExit("a");
    assertEquals(List.of("a:enter"), enter("a"));
    fix(null);
    assertEquals(List.of(), events);
  }

  @Test
  public void afterAnExitACheckThatEndsInsideHoldsNothingBack() throws Exception {
    add(spec("a"));
    enter("a");
    assertEquals(List.of("a:exit"), exit("a"));
    // It came inside while it was not registered; then an uncertain exit.
    sleep(6 * 60 * 1000);
    List<String> events = uncertainExit("a");
    fix(at(0, 5));
    assertEquals(List.of(), events);
    assertEquals(List.of("a:enter"), enter("a"));
  }

  @Test
  public void anEnterThatWasMissedComesWhenAddedAgainDuringTheCheck() throws Exception {
    add(spec("a"));
    exit("a");
    // The system missed the enter.
    sleep(6 * 60 * 1000);
    List<String> events = uncertainExit("a");
    log.clear();
    add(spec("a"));
    assertEquals(List.of("a:enter,dwell"), log);
    assertEquals(List.of("a:enter"), enter("a"));
    fix(at(0, 5));
    assertEquals(List.of(), events);
  }

  @Test
  public void aDwellTimeThatStartedDuringTheExitCheckGoesOn() throws Exception {
    GeofenceSpec spec = GeofenceSpec.parse(json("a").put("dwellMillis", 600_000));
    add(spec);
    enter("a");
    uncertainExit("a");
    enter("a");
    log.clear();
    sleep(9 * 60 * 1000);
    add(spec);
    assertEquals(List.of(), log);
  }

  @Test
  public void anExitHeldBackEndsWhenReplaced() throws Exception {
    add(spec("a"));
    uncertainExit("a");
    fix(at(0, 5));
    add(larger("a"));
    assertEquals(Set.of(), store.heldExits());
    assertEquals(List.of("a:enter"), enter("a"));
  }

  @Test
  public void sameAndNewTogether() throws Exception {
    add(spec("a"));
    enter("a");
    later();
    log.clear();
    assertEquals(OK, add(spec("a"), spec("b")));
    assertEquals(List.of("b:enter,dwell", "a:exit"), log);
  }

  @Test
  public void aFailedAddLeavesTheSameContentAsItWas() throws Exception {
    add(spec("a"));
    add(spec("b"));
    enter("b");
    uncertainExit("a");
    fix(at(0, 5));
    List<String> events = uncertainExit("a");
    log.clear();
    refused.add("c");
    assertEquals(FAILED, add(spec("a"), larger("b"), spec("c")));
    assertEquals(List.of("a", "b"), new ArrayList<>(store.geofences().keySet()));
    assertEquals(200, store.geofences().get("b").radius, 0);
    assertEquals(200, radius("b"), 0);
    assertEquals(Set.of("a", "b"), system.keySet());
    // Its exit check goes on.
    fix(at(1000, 5));
    assertEquals(List.of("a:exit"), events);
    // Known as before: added again, no initial trigger.
    log.clear();
    refused.clear();
    add(spec("a"), spec("b"));
    assertEquals(List.of("a:enter,dwell", "b:exit"), log);
  }

  @Test
  public void whatAFailedAddCouldNotPutBackIsRegisteredByTheNext() throws Exception {
    add(spec("a"));
    refused.add("b");
    slow = true;
    GeofenceSpec b = GeofenceSpec.parse(json("b").put("initialTrigger", false));
    List<Integer> result = add(larger("a"), b);
    // The larger one is registered, the other one is refused.
    answer();
    refused.add("a");
    answer();
    // Putting the first one back is refused too.
    answer();
    assertEquals(FAILED, result);
    assertEquals(300, radius("a"), 0);
    slow = false;
    refused.clear();
    assertEquals(OK, add(spec("a")));
    assertEquals(200, radius("a"), 0);
  }

  private double radius(String id) {
    return system.get(id).getRadius();
  }

  @Test
  public void addedAgainIsTheNewest() throws Exception {
    add(spec("a"));
    add(spec("b"));
    add(spec("a"));
    assertEquals(List.of("b", "a"), new ArrayList<>(store.geofences().keySet()));
  }

  @Test
  public void addedAgainBeforeTheFirstIsDone() throws Exception {
    slow = true;
    List<Integer> first = add(spec("a"));
    List<Integer> second = add(spec("a"));
    answer();
    assertEquals(OK, first);
    assertEquals(OK, second);
    assertEquals(List.of("a:enter,dwell"), log);
  }

  @Test
  public void addedAgainBeforeTheFirstFails() throws Exception {
    slow = true;
    refused.add("a");
    List<Integer> first = add(spec("a"));
    List<Integer> second = add(spec("a"));
    answer();
    assertEquals(FAILED, first);
    refused.clear();
    answer();
    // Nothing was registered: the second one is new.
    assertEquals(OK, second);
    assertEquals(List.of("a:enter,dwell", "a:enter,dwell"), log);
    assertEquals(Set.of("a"), system.keySet());
    assertEquals(Set.of("a"), store.geofences().keySet());
  }

  @Test
  public void addedAgainAfterTheFirstRanOutOfTime() throws Exception {
    slow = true;
    refused.add("a");
    add(spec("a"));
    shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(Serial.TIMEOUT_MILLIS));
    Runnable late = unanswered.remove(0);
    slow = false;
    refused.clear();
    log.clear();
    // Whether the first one was registered is not known: the second one is
    // registered as new.
    assertEquals(OK, add(spec("a")));
    assertEquals(List.of("-all", "a:enter,dwell"), log);
    // The first one fails late: the second one stays.
    refused.add("a");
    late.run();
    refused.clear();
    idle();
    assertEquals(Set.of("a"), store.geofences().keySet());
    assertEquals(Set.of("a"), system.keySet());
    assertFalse(log.subList(2, log.size()).contains("a:enter,dwell"));
  }

  @Test
  public void registeredFromTheStartWithoutASecondEnter() throws Exception {
    add(spec("a"));
    enter("a");
    // As after an error of the system: the registrations are not known.
    store.markStale();
    log.clear();
    assertEquals(OK, add(spec("a")));
    assertEquals(List.of("-all", "a:exit"), log);
    assertEquals(0, store.stale());
  }

  @Test
  public void addedAgainAfterTheProcessEndedDuringTheFirst() throws Exception {
    slow = true;
    add(spec("a"));
    // The process ends; its registration may never have reached the system.
    Serial.reset();
    unanswered.clear();
    slow = false;
    log.clear();
    add(spec("a"));
    assertEquals(List.of("a:enter,dwell"), log);
  }

  @Test
  public void refusedWithLocationOffIsRegisteredLater() throws Exception {
    add(spec("a"));
    enter("a");
    LocationManager lm = context.getSystemService(LocationManager.class);
    shadowOf(lm).setLocationEnabled(false);
    assertEquals(List.of(WhereaboutsGeofenceBridge.UNAVAILABLE), add(spec("a")));
    // The system drops it.
    system.clear();
    shadowOf(lm).setLocationEnabled(true);
    GeofenceBackend.locationChanged();
    log.clear();
    assertEquals(OK, add(spec("a")));
    assertEquals(List.of("a:exit"), log);
    assertEquals(Set.of("a"), system.keySet());
  }

  @Test
  public void locationChangedWhileAddingItIsRegisteredAgain() throws Exception {
    slow = true;
    add(spec("a"));
    GeofenceBackend.locationChanged();
    answer();
    // The system dropped it.
    system.clear();
    slow = false;
    add(spec("a"));
    assertEquals(Set.of("a"), system.keySet());
  }

  @Test
  public void whenAskedAgainIsStoredUntilRemoved() throws Exception {
    // Both exits may come to a later process.
    add(spec("a"));
    enter("a");
    later();
    add(spec("a"));
    assertEquals(SystemClock.elapsedRealtime(), new GeofenceStore(context).askedAgain("a"));
    store.putGeofences(Map.of());
    assertTrue(store.askedAgain("a") < 0);
  }

  /** Geofences 22 km north. */
  private static List<GeofenceSpec> far(int count) throws Exception {
    List<GeofenceSpec> result = new ArrayList<>();
    for (int i = 0; i < count; i++) {
      result.add(GeofenceSpec.parse(json("far" + i).put("latitude", 35.2)));
    }
    return result;
  }

  @Test
  public void chosenByTheRotationWhenAddedAgainItsEnterIsAskedFor() throws Exception {
    store.putRotation(Rotation.NEAREST);
    position = at(22_200, 5);
    GeofenceSpec near = GeofenceSpec.parse(json("a").put("initialTrigger", false));
    List<GeofenceSpec> all = far(GeofenceBackend.SYSTEM_LIMIT);
    all.add(near);
    add(all.toArray(new GeofenceSpec[0]));
    assertFalse(system.containsKey("a"));
    log.clear();
    // The device moved to it; its boundary exit is not handled yet.
    position = at(0, 5);
    add(near);
    assertTrue(log.contains("a:enter,dwell"));
  }

  @Test
  public void aFailedAddKeepsAnExitHeldBackOfOneItMadeRoomFor() throws Exception {
    store.putRotation(Rotation.NEWEST);
    add(spec("a"));
    uncertainExit("a");
    fix(at(0, 5));
    GeofenceSpec[] specs = new GeofenceSpec[GeofenceBackend.SYSTEM_LIMIT + 1];
    specs[0] = spec("a");
    for (int i = 1; i < specs.length; i++) specs[i] = spec("n" + i);
    refused.add("n1");
    assertEquals(FAILED, add(specs));
    assertEquals(Set.of("a"), system.keySet());
    assertEquals(Set.of("a"), store.heldExits());
  }
}
