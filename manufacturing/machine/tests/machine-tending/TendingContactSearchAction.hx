import nativekit.sim.SimContact;

typedef TendingContactLoad = {
  var axialN:Float;
  var resultantN:Float;
  var maximumContactN:Float;
  var summedMagnitudesN:Float;
  var vector:Array<Float>;
}

/** The limits one search supervises; it names one `contact` or several `expectedContacts`. */
typedef TendingContactSearchLimits = {
  @:optional var contact:String;
  @:optional var expectedContacts:Array<String>;
  @:optional var restGapLimitMm:Float;
  var commandTravelMm:Float;
  var timeoutSeconds:Float;
  var forceLimitN:Float;
  var contactThresholdN:Float;
  var commandSpeedMmPerSecond:Float;
  var speedLimitMmPerSecond:Float;
  var totalPointSpeedLimitMmPerSecond:Float;
  var stableSamples:Int;
  var numericalPenetrationLimitMm:Float;
}

/** One feedback sample observed during a bounded contact search. */
typedef TendingContactSearchSample = {
  var dt:Float;
  var travelMm:Float;
  var contacts:Array<String>;
  var forceN:Float;
  var penetrationMm:Float;
  var speedMmPerSecond:Float;
  var atRest:Bool;
  @:optional var totalPointSpeedMmPerSecond:Float;
  @:optional var observedGapMm:Null<Float>;
}

/** Bounded, one-way contact search. A contact requests a hold, never a retry. */
class TendingContactSearchAction {
  public private(set) var holding = false;
  public private(set) var complete = false;
  public private(set) var stopped = false;
  public private(set) var failure:Null<String> = null;
  final expected:Array<String>;
  final travelLimit:Float;
  final timeout:Float;
  final forceLimit:Float;
  final threshold:Float;
  final speedLimit:Float;
  final totalSpeedLimit:Float;
  final stableRequired:Int;
  final restGapLimit:Null<Float>;
  var elapsed = 0.0;
  var holdElapsed = 0.0;
  var stable = 0;
  public function new(policy:TendingContactSearchLimits) {
    expected = contactNames(policy);
    travelLimit = policy.commandTravelMm;
    timeout = policy.timeoutSeconds;
    forceLimit = policy.forceLimitN;
    threshold = policy.contactThresholdN;
    speedLimit = policy.speedLimitMmPerSecond;
    totalSpeedLimit = policy.totalPointSpeedLimitMmPerSecond;
    stableRequired = policy.stableSamples;
    restGapLimit = policy.restGapLimitMm;
    if (restGapLimit != null && (!Math.isFinite(restGapLimit) || restGapLimit <= 0 || restGapLimit > 0.01
      || expected.length != 1)) {
      throw "Touch-and-rest locating needs one stop and at most 0.01 mm observed gap";
    }
    if (expected.length == 0 || stableRequired < 1
      || policy.numericalPenetrationLimitMm != 0.001) {
      throw "Invalid locating identity or penetration policy";
    }
    for (i in 0...expected.length) {
      if (expected[i].length == 0
        || expected.indexOf(expected[i]) != i) {
        throw "Invalid contact search identity";
      }
    }
    for (v in [travelLimit, timeout, forceLimit,
      threshold, speedLimit, totalSpeedLimit]) {
      if (!Math.isFinite(v) || v <= 0) throw "Invalid locating bound";
    }
    if (totalSpeedLimit < speedLimit) throw "Total point speed cannot be below the closing point-speed limit";
    if (threshold >= forceLimit) throw "Locating threshold must be below its force limit";
    {
      final command = policy.commandSpeedMmPerSecond;
      if (!Math.isFinite(command) || command <= 0
        || command > speedLimit * 0.25) {
        throw "Locating command needs explicit margin below measured point-speed limit";
      }
    }
  }
  /** The contacts `policy` searches for, by name. */
  public static function contactNames(policy:TendingContactSearchLimits):Array<String> {
    final several = policy.expectedContacts;
    final single = policy.contact;
    if (several != null) return several;
    if (single == null) throw "Invalid contact search identity";
    return [single];
  }
  public function observe(sample:TendingContactSearchSample):Void {
    if (stopped || complete) return;
    final dt = sample.dt;
    final travelMm = sample.travelMm;
    final contacts = sample.contacts;
    final forceN = sample.forceN;
    final penetrationMm = sample.penetrationMm;
    final speedMmPerSecond = sample.speedMmPerSecond;
    final atRest = sample.atRest;
    final observedGapMm = sample.observedGapMm;
    final totalSpeed:Float = sample.totalPointSpeedMmPerSecond ?? speedMmPerSecond;
    elapsed += dt;
    if (holding) holdElapsed += dt;
    if (!Math.isFinite(dt) || dt <= 0 || contacts == null) {
      stop("invalid locating feedback");
      return;
    }
    for (v in [travelMm, forceN, penetrationMm, speedMmPerSecond, totalSpeed]) {
      if (!Math.isFinite(v) || v < 0) {
        stop("invalid locating feedback");
        return;
      }
    }
    var loaded = false;
    if (forceN >= threshold) {
      for (name in contacts) {
        if (expected.contains(name)) loaded = true;
      }
    }
    if (elapsed > timeout || holdElapsed > 2) stop("locating timeout");
    else if (travelMm > travelLimit + 0.000001) stop("locating travel exceeded");
    else if (penetrationMm > 0.001) stop("locating penetration exceeded");
    else if (forceN > forceLimit) stop("locating force exceeded");
    else if (!holding && !loaded && speedMmPerSecond > speedLimit) stop("locating closing speed exceeded");
    else if (totalSpeed > totalSpeedLimit) {
      stop("locating total point speed exceeded");
    }
    else {
      for (name in contacts) {
        if (!expected.contains(name)) stop("unexpected locating contact: " + name);
      }
      if (stopped) return;
      if (loaded) holding = true;
      var nearStop = false;
      if (holding && restGapLimit != null) {
        if (observedGapMm == null || !Math.isFinite(observedGapMm) || observedGapMm < -0.001) {
          stop("invalid observed stop gap");
          return;
        }
        nearStop = observedGapMm <= restGapLimit;
      }
      if (holding && (restGapLimit != null ? nearStop : loaded) && atRest) stable++;
      else stable = 0;
      if (stable >= stableRequired) complete = true;
    }
  }
  public function finishSearch():Void {
    if (!complete && !holding && !stopped) stop("expected contact not found within search corridor");
  }
  function stop(reason:String):Void {
    stopped = true;
    failure = reason;
  }
  /** Forces are world-axis forces on bodyA; body ordering must not change the load. */
  public static function contactLoad(contacts:Array<SimContact>,
      body:Int, axis:Array<Float>):TendingContactLoad {
    if (axis.length != 3) throw "Contact load needs three axis coordinates";
    var norm = 0.0;
    for (v in axis) {
      if (!Math.isFinite(v)) throw "Invalid contact axis";
      norm += v * v;
    }
    if (Math.abs(norm - 1) > 0.000001) throw "Contact load axis must be unit length";
    final vector = [0.0, 0, 0];
    var axial = 0.0;
    var maximum = 0.0;
    var summed = 0.0;
    for (contact in contacts) {
      if ((contact.bodyA
        == body) == (contact.bodyB == body)) {
        throw "Contact load must belong to exactly one selected body";
      }
      final force = contact.force;
      if (force.length != 3) throw "Contact load requires a measured force vector";
      final sign = contact.bodyA == body ? 1.0 : -1.0;
      var squared = 0.0;
      var projection = 0.0;
      for (i in 0...3) {
        final v = force[i];
        if (!Math.isFinite(v)) throw "Contact force must be finite";
        vector[i] += sign * v;
        squared += v * v;
        projection += v * axis[i];
      }
      axial += Math.abs(projection);
      final magnitude = Math.sqrt(squared);
      maximum = Math.max(maximum, magnitude);
      summed += magnitude;
    }
    var squared = 0.0;
    for (v in vector) squared += v * v;
    return {
      axialN: axial,
      resultantN: Math.sqrt(squared),
      maximumContactN: maximum,
      summedMagnitudesN: summed,
      vector: vector
    };
  }
  /** Upper bound on closing velocity of any hull point, including rotation. */
  public static function closingPointSpeed(normalVelocity:Float,
      angularSpeed:Float, radius:Float):Float return Math.max(0,
    -normalVelocity) + radius * angularSpeed;
  public static function checks():Int {
    final stop = "vise/end-stop";
    final p:TendingContactSearchLimits = {
      contact: stop,
      commandTravelMm: 0.65,
      timeoutSeconds: 180.0,
      forceLimitN: 5.0,
      contactThresholdN: 0.05,
      commandSpeedMmPerSecond: 0.0025,
      speedLimitMmPerSecond: 0.01,
      totalPointSpeedLimitMmPerSecond: 0.05,
      stableSamples: 10,
      numericalPenetrationLimitMm: 0.001
    };
    final good = TendingContactSearchAction(p);
    good.observe({
      dt: 0.01,
      travelMm: 0.2,
      contacts: [],
      forceN: 0,
      penetrationMm: 0,
      speedMmPerSecond: 0.005,
      atRest: false
    });
    if (good.holding || good.complete) throw "Free travel claimed locating contact";
    good.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [stop],
      forceN: 0.2,
      penetrationMm: 0.0001,
      speedMmPerSecond: 0.005,
      atRest: false
    });
    if (!good.holding || good.complete) throw "First contact must hold before completion";
    for (_ in 0...10) {
      good.observe({
        dt: 0.01,
        travelMm: 0.5,
        contacts: [stop],
        forceN: 0.2,
        penetrationMm: 0.0001,
        speedMmPerSecond: 0,
        atRest: true
      });
    }
    if (!good.complete || good.stopped) throw "Stable end-stop locating failed";
    for (mode in 0...8) {
      var bad = TendingContactSearchAction(p);
      bad.observe({
        dt: mode == 0 ? 181 : 0.01,
        travelMm: mode == 1 ? 0.651 : 0.5,
        contacts: if (mode == 2) ["wrong fixture"] else if (mode == 5) [] else [stop],
        forceN: if (mode == 3) 5.1 else if (mode == 5) 0 else 0.2,
        penetrationMm: mode == 4 ? 0.0011 : 0,
        speedMmPerSecond: mode == 5 ? 0.011 : 0,
        atRest: false
      });
      if (mode == 6) {
        bad.observe({
          dt: 2.1,
          travelMm: 0.5,
          contacts: [],
          forceN: 0,
          penetrationMm: 0,
          speedMmPerSecond: 0,
          atRest: true
        });
      }
      if (mode == 7) {
        bad = TendingContactSearchAction(p);
        bad.finishSearch();
      }
      if (!bad.stopped || bad.complete) throw "Locating fault did not latch: " + mode;
      bad.observe({
        dt: 0.01,
        travelMm: 0.5,
        contacts: [stop],
        forceN: 0.2,
        penetrationMm: 0,
        speedMmPerSecond: 0,
        atRest: true
      });
      if (!bad.stopped || bad.complete) throw "Locating fault retried itself";
    }
    if (closingPointSpeed(0.000156,
      0, 0.04) != 0 || closingPointSpeed(-0.000156, 0, 0.04) != 0.000156 || Math.abs(closingPointSpeed(0.000156,
      0.01,
      0.04) - 0.0004) > 1e-12) {
      throw "Directional point-speed bound lost recoil or rotation";
    }
    final recoil = TendingContactSearchAction(p);
    recoil.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [],
      forceN: 0,
      penetrationMm: 0,
      speedMmPerSecond: 0,
      atRest: false,
      totalPointSpeedMmPerSecond: 0.051
    });
    if (!recoil.stopped) throw "Outward recoil bypassed its total-speed limit";
    final settling = TendingContactSearchAction(p);
    settling.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [stop],
      forceN: 0.2,
      penetrationMm: 0.0001,
      speedMmPerSecond: 0.005,
      atRest: false,
      totalPointSpeedMmPerSecond: 0.005
    });
    settling.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [stop],
      forceN: 0.2,
      penetrationMm: 0.0001,
      speedMmPerSecond: 0.02,
      atRest: false,
      totalPointSpeedMmPerSecond: 0.03
    });
    if (settling.stopped
      || settling.complete || !settling.holding) {
      throw "Bounded contact settling must hold without releasing";
    }
    settling.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [stop],
      forceN: 0.2,
      penetrationMm: 0.0001,
      speedMmPerSecond: 0.02,
      atRest: false,
      totalPointSpeedMmPerSecond: 0.051
    });
    if (!settling.stopped) throw "Contact hold bypassed its total point-speed ceiling";
    final touch = TendingContactSearchAction(p);
    touch.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [stop],
      forceN: 0.2,
      penetrationMm: 0.0001,
      speedMmPerSecond: 0.02,
      atRest: false,
      totalPointSpeedMmPerSecond: 0.03
    });
    if (touch.stopped || !touch.holding || touch.complete) throw "First loaded contact must request a bounded hold";
    function copyPolicy():TendingContactSearchLimits return {
      contact: p.contact,
      commandTravelMm: p.commandTravelMm,
      timeoutSeconds: p.timeoutSeconds,
      forceLimitN: p.forceLimitN,
      contactThresholdN: p.contactThresholdN,
      commandSpeedMmPerSecond: p.commandSpeedMmPerSecond,
      speedLimitMmPerSecond: p.speedLimitMmPerSecond,
      totalPointSpeedLimitMmPerSecond: p.totalPointSpeedLimitMmPerSecond,
      stableSamples: p.stableSamples,
      numericalPenetrationLimitMm: p.numericalPenetrationLimitMm
    };
    final support = copyPolicy();
    support.expectedContacts = ["parallel/0", "parallel/1"];
    final multiple = TendingContactSearchAction(support);
    for (_ in 0...10) {
      multiple.observe({
        dt: 0.01,
        travelMm: 0.5,
        contacts: ["parallel/1"],
        forceN: 0.2,
        penetrationMm: 0.0001,
        speedMmPerSecond: 0,
        atRest: true
      });
    }
    if (!multiple.complete || multiple.stopped) throw "Named support subset did not establish a stable contact search";
    final wrong = TendingContactSearchAction(support);
    wrong.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: ["wrong support"],
      forceN: 0.2,
      penetrationMm: 0,
      speedMmPerSecond: 0,
      atRest: false
    });
    if (!wrong.stopped) throw "Support search accepted an unrelated contact";
    function measured(bodyA:Int, bodyB:Int, force:Array<Float>):SimContact return SimContact(bodyA, bodyB, 0, true,
      true, force);
    final forces = [
      measured(7, 8, [1.7, 0.0, 2.35]),
      measured(8, 7, [1.55, 0.0, -1.6])
    ];
    final load = contactLoad(forces, 7, [0.0, 0, 1]);
    if (Math.abs(load.axialN - 3.95) > 1e-12
      || load.resultantN >= 5 || load.summedMagnitudesN <= 5 || load.maximumContactN
      >= 5) {
      throw "Opposing friction must cancel only in the resultant, not axial/contact loads";
    }
    final swapped = [
      measured(8, 7, [-1.7, 0.0, -2.35]),
      measured(7, 8, [-1.55, 0.0, 1.6])
    ];
    final other = contactLoad(swapped, 7, [0.0, 0, 1]);
    if (Math.abs(load.resultantN - other.resultantN) > 1e-12) throw "Body ordering changed measured resultant";
    var rejected = false;
    try contactLoad(forces, 99, [0.0, 0, 1]) catch (_:Exception) rejected = true;
    if (!rejected) throw "Unrelated-body force was accepted";
    final datum = copyPolicy();
    datum.restGapLimitMm = 0.01;
    final recoiled = TendingContactSearchAction(datum);
    recoiled.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [stop],
      forceN: 0.2,
      penetrationMm: 0.0001,
      speedMmPerSecond: 0.005,
      atRest: false,
      totalPointSpeedMmPerSecond: 0.005,
      observedGapMm: -0.0001
    });
    for (_ in 0...10) {
      recoiled.observe({
        dt: 0.01,
        travelMm: 0.5,
        contacts: [],
        forceN: 0,
        penetrationMm: 0,
        speedMmPerSecond: 0,
        atRest: true,
        totalPointSpeedMmPerSecond: 0,
        observedGapMm: 0.002
      });
    }
    if (!recoiled.complete
      || recoiled.stopped) {
      throw "Measured touch followed by bounded stationary recoil did not locate";
    }
    final untouched = TendingContactSearchAction(datum);
    for (_ in 0...10) {
      untouched.observe({
        dt: 0.01,
        travelMm: 0.5,
        contacts: [],
        forceN: 0,
        penetrationMm: 0,
        speedMmPerSecond: 0,
        atRest: true,
        totalPointSpeedMmPerSecond: 0,
        observedGapMm: 0.002
      });
    }
    if (untouched.holding || untouched.complete) throw "Near-stop geometry fabricated a touch";
    for (gap in [0.011, 0.02]) {
      final distant = TendingContactSearchAction(datum);
      distant.observe({
        dt: 0.01,
        travelMm: 0.5,
        contacts: [stop],
        forceN: 0.2,
        penetrationMm: 0,
        speedMmPerSecond: 0,
        atRest: false,
        totalPointSpeedMmPerSecond: 0,
        observedGapMm: 0
      });
      for (_ in 0...10) {
        distant.observe({
          dt: 0.01,
          travelMm: 0.5,
          contacts: [],
          forceN: 0,
          penetrationMm: 0,
          speedMmPerSecond: 0,
          atRest: true,
          totalPointSpeedMmPerSecond: 0,
          observedGapMm: gap
        });
      }
      if (distant.complete) throw "Touch history admitted excessive recoil";
      distant.observe({
        dt: 2.1,
        travelMm: 0.5,
        contacts: [],
        forceN: 0,
        penetrationMm: 0,
        speedMmPerSecond: 0,
        atRest: true,
        totalPointSpeedMmPerSecond: 0,
        observedGapMm: gap
      });
      if (!distant.stopped) throw "Distant contact hold failed to latch a stop";
    }
    final missingGap = TendingContactSearchAction(datum);
    missingGap.observe({
      dt: 0.01,
      travelMm: 0.5,
      contacts: [stop],
      forceN: 0.2,
      penetrationMm: 0,
      speedMmPerSecond: 0,
      atRest: true
    });
    if (!missingGap.stopped) throw "Touch-and-rest locating admitted missing gap observation";
    return 25;
  }
}
