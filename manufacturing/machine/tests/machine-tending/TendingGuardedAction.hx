typedef TendingGuardedActionResult = {
  var complete:Bool;
  var stopped:Bool;
  var failure:Null<String>;
  var stopResponse:String;
  var hardwareReady:Bool;
  var hasForceAndSpeedLimits:Bool;
  var maxTravelMm:Float;
  var timeoutSeconds:Float;
  var numericalPenetrationLimitMm:Float;
  var requireContactAtArrival:Bool;
  var forceLimitN:Null<Float>;
  var speedLimitMmPerSecond:Null<Float>;
}

/** One feedback sample observed during a guarded contact transition. */
typedef TendingGuardedObservation = {
  var dt:Float;
  var travelMm:Float;
  var contacts:Array<String>;
  var penetrationMm:Float;
  var arrived:Bool;
  var separating:Bool;
  @:optional var forceN:Null<Float>;
  @:optional var speedMmPerSecond:Null<Float>;
}

/** Contact supervisor over an already approved path, with latched stop/hold on failure. */
class TendingGuardedAction {
  public final expected:Array<String>;
  public final forceLimitN:Null<Float>;
  public final speedLimitMmPerSecond:Null<Float>;
  public private(set) var stopped:Bool = false;
  public private(set) var complete:Bool = false;
  public private(set) var failure:Null<String> = null;
  var elapsed:Float = 0;
  public function new(expected:Array<String>,
      public final maxTravelMm:Float,
      public final timeoutSeconds:Float,
      ?forceLimitN:Float,
      ?speedLimitMmPerSecond:Float,
      public final requireContactAtArrival:Bool = true) {
    if (expected.length == 0 || !Math.isFinite(maxTravelMm) || maxTravelMm <= 0 || !Math.isFinite(timeoutSeconds)
      || timeoutSeconds <= 0) {
      throw "Guarded action needs contact identities and finite bounds";
    }
    for (v in [forceLimitN, speedLimitMmPerSecond]) {
      if (v != null
        && (!Math.isFinite(v) || v <= 0)) {
        throw "Qualified force/speed limits must be positive";
      }
    }
    this.expected = expected.copy();
    this.forceLimitN = forceLimitN;
    this.speedLimitMmPerSecond = speedLimitMmPerSecond;
  }
  public function hasForceAndSpeedLimits():Bool return forceLimitN != null && speedLimitMmPerSecond != null;
  public function observe(sample:TendingGuardedObservation):Void {
    if (stopped || complete) return;
    final dt = sample.dt;
    final travelMm = sample.travelMm;
    final contacts = sample.contacts;
    final penetrationMm = sample.penetrationMm;
    final arrived = sample.arrived;
    final separating = sample.separating;
    final forceN = sample.forceN;
    final speedMmPerSecond = sample.speedMmPerSecond;
    elapsed += dt;
    if (!Math.isFinite(dt) || dt <= 0 || !Math.isFinite(travelMm)
      || travelMm < 0 || !Math.isFinite(penetrationMm) || penetrationMm < 0) {
      stop("invalid feedback");
    }
    else if (elapsed > timeoutSeconds) stop("timeout");
    else if (travelMm > maxTravelMm + 1e-6) stop("approved travel exceeded");
    else if (penetrationMm > 0.001) stop("penetration exceeds numerical contact tolerance");
    else if (forceLimitN != null && (forceN == null
      || !Math.isFinite(forceN) || Math.abs(forceN) > forceLimitN)) {
      stop("force limit or feedback failure");
    }
    else if (speedLimitMmPerSecond != null && (speedMmPerSecond == null || !Math.isFinite(speedMmPerSecond)
      || Math.abs(speedMmPerSecond) > speedLimitMmPerSecond)) {
      stop("speed limit or feedback failure");
    }
    else {
      for (contact in contacts) {
        if (!expected.contains(contact)) stop("unexpected contact: " + contact);
      }
      if (!stopped && arrived) {
        if (separating ? contacts.length == 0 : !requireContactAtArrival || contacts.length > 0) complete = true;
        else stop(separating ? "contact did not separate" : "expected contact missing");
      }
    }
  }
  function stop(reason:String):Void {
    stopped = true;
    failure = reason;
  }
  public function result():TendingGuardedActionResult return {
    complete: complete,
    stopped: stopped,
    failure: failure,
    stopResponse: "stop robot motion, retain payload/gripper state, inhibit further production; no automatic retry or blind retreat",
    hardwareReady: false,
    hasForceAndSpeedLimits: hasForceAndSpeedLimits(),
    maxTravelMm: maxTravelMm,
    timeoutSeconds: timeoutSeconds,
    numericalPenetrationLimitMm: 0.001,
    requireContactAtArrival: requireContactAtArrival,
    forceLimitN: forceLimitN,
    speedLimitMmPerSecond: speedLimitMmPerSecond
  };
  public static function checks():Int {
    final good = TendingGuardedAction(["stock/seat"], 10, 5);
    good.observe({
      dt: 0.01,
      travelMm: 10,
      contacts: ["stock/seat"],
      penetrationMm: 0,
      arrived: true,
      separating: false
    });
    if (!good.complete
      || good.hasForceAndSpeedLimits()) {
      throw "Model contact completion or hardware qualification is wrong";
    }
    final separated = TendingGuardedAction(["stock/seat"], 10, 5);
    separated.observe({
      dt: 0.01,
      travelMm: 10,
      contacts: [],
      penetrationMm: 0,
      arrived: true,
      separating: true
    });
    if (!separated.complete) throw "Guarded separation did not complete";
    for (mode in 0...10) {
      // Force/speed values are fault-test fixtures, never a hardware configuration.
      final guard = TendingGuardedAction(["stock/seat"],
        10,
        5,
        mode >= 5 ? 10 : null,
        mode == 6 || mode == 8 ? 2 : null);
      guard.observe({
        dt: mode == 0 ? 6 : 0.01,
        travelMm: mode == 1 ? 11 : 10,
        contacts: if (mode == 2) ["robot/fixture"] else if (mode == 3) [] else ["stock/seat"],
        penetrationMm: if (mode == 4) 0.002 else if (mode == 9) -0.001 else 0,
        arrived: true,
        separating: false,
        forceN: if (mode == 7) null else if (mode == 5) 11 else 0,
        speedMmPerSecond: if (mode == 8) null else if (mode == 6) 3 else 0
      });
      if (!guard.stopped || guard.complete) throw "Guarded fault did not latch";
      guard.observe({
        dt: 0.01,
        travelMm: 0,
        contacts: ["stock/seat"],
        penetrationMm: 0,
        arrived: true,
        separating: false,
        forceN: 0,
        speedMmPerSecond: 0
      });
      if (!guard.stopped) throw "Guarded failure retried itself";
    }
    final stuck = TendingGuardedAction(["stock/seat"], 10, 5);
    stuck.observe({
      dt: 0.01,
      travelMm: 10,
      contacts: ["stock/seat"],
      penetrationMm: 0,
      arrived: true,
      separating: true
    });
    if (!stuck.stopped) throw "Guarded separation accepted persistent contact";
    final carried = TendingGuardedAction(["stock/seat"], 10, 5, null, null, false);
    carried.observe({
      dt: 0.01,
      travelMm: 10,
      contacts: [],
      penetrationMm: 0,
      arrived: true,
      separating: false
    });
    if (!carried.complete) throw "A fully gripped placement requires support force before release";
    for (contact in ["wrong fixture", "stock/seat"]) {
      final placement = TendingGuardedAction(["stock/seat"], 10, 5, null, null, false);
      placement.observe({
        dt: 0.01,
        travelMm: 10,
        contacts: [contact],
        penetrationMm: contact == "stock/seat" ? 0.002 : 0,
        arrived: true,
        separating: false
      });
      if (!placement.stopped) throw "Optional pre-release contact bypassed collision supervision";
    }
    return 16;
  }
}
