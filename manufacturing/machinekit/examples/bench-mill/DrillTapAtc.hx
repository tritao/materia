import machinekit.milling.MillToolTurret;

/** What the changer observes before each step. */
typedef TurretSignals = {
  var spindleStopped:Bool;
  var oriented:Bool;
  var airPa:Float;
  var clamped:Bool;
  var released:Bool;
  var toolPresent:Bool;
  var swungIn:Bool;
  var parked:Bool;
  var indexed:Bool;
  var zAtTarget:Bool;
  var doorClosed:Bool;
  var pocketOccupied:Array<Bool>;
}

/** One interlock: the condition a step needs, the signal values that satisfy it and a change that breaks it. */
typedef TurretInterlock = {
  name:String,
  ok:TurretSignals->Bool,
  holds:TurretSignals->TurretSignals,
  breaks:TurretSignals->TurretSignals
};

/** One exchange step: the joint targets it commands (Z, swing, index in the turret's joint units; drawbar release
 * true/false) and how long it takes. */
typedef TurretStep = {
  var name:String;
  var seconds:Float;
  var z:Null<Float>;
  var swing:Null<Float>;
  var index:Null<Float>;
  var release:Null<Bool>;
  var requires:Array<TurretInterlock>;
}

/** The drill-tap turret's exchange sequence (DRILL_TAP_PLAN.md DT5). Z zero is the top stop; the exchange is at the
 * top of the working stroke, `-toolChangeHeight`, where the pocket plane meets the gauge line. Ownership changes
 * only when a step completes. Durations are assumed actuator figures and the DT3 Z rapid, until hardware measures them.
 */
class DrillTapAtc {
  public static inline var MIN_AIR:Float = 500000;
  public static inline var STOP_SECONDS:Float = 0.6;
  public static inline var ORIENT_SECONDS:Float = 0.3;
  public static inline var SWING_SECONDS:Float = 0.35;
  public static inline var DRAWBAR_SECONDS:Float = 0.12;
  public static inline var INDEX_SETTLE_SECONDS:Float = 0.15;
  /** Z rapid and acceleration (drill-tap requirements: 30 m/min, 5 m/s²). */
  public static inline var Z_RAPID:Float = 500;
  public static inline var Z_ACCELERATION:Float = 5000;

  public final turret:MillToolTurret;
  public final exchangeZ:Float;
  /** Pocket of each tool; the spindle's tool keeps its pocket while it is out. */
  public final pocketOf:Map<String, Int> = [];
  public var loaded(default, null):String;

  public function new(turret:MillToolTurret, toolChangeHeight:Float, tools:Array<String>, loaded:String) {
    this.turret = turret;
    exchangeZ = -toolChangeHeight;
    if (tools.length > turret.pockets) throw "More tools than turret pockets";
    for (i in 0...tools.length) pocketOf.set(tools[i], i);
    if (!pocketOf.exists(loaded)) throw 'Unknown loaded tool $loaded';
    this.loaded = loaded;
  }

  public function pocket(tool:String):Int {
    var found = pocketOf.get(tool);
    if (found == null) throw 'Unknown tool $tool';
    return found;
  }

  /** Trapezoidal (or triangular) move time. */
  public static function moveSeconds(distance:Float, speed:Float, acceleration:Float):Float {
    var d = Math.abs(distance), ramp = speed * speed / acceleration;
    return d <= ramp ? 2 * Math.sqrt(d / acceleration) : d / speed + speed / acceleration;
  }

  static function require(name:String, ok:TurretSignals->Bool, holds:TurretSignals->TurretSignals,
      breaks:TurretSignals->TurretSignals):TurretInterlock
    return {name: name, ok: ok, holds: holds, breaks: breaks};

  static function withSignals(s:TurretSignals,
      ?spindleStopped:Bool,
      ?oriented:Bool,
      ?airPa:Float,
      ?clamped:Bool,
      ?released:Bool,
      ?toolPresent:Bool,
      ?swungIn:Bool,
      ?parked:Bool,
      ?indexed:Bool,
      ?zAtTarget:Bool,
      ?doorClosed:Bool,
      ?pocketOccupied:Array<Bool>):TurretSignals
    return {
      spindleStopped: spindleStopped == null ? s.spindleStopped : spindleStopped,
      oriented: oriented == null ? s.oriented : oriented,
      airPa: airPa == null ? s.airPa : airPa,
      clamped: clamped == null ? s.clamped : clamped,
      released: released == null ? s.released : released,
      toolPresent: toolPresent == null ? s.toolPresent : toolPresent,
      swungIn: swungIn == null ? s.swungIn : swungIn,
      parked: parked == null ? s.parked : parked,
      indexed: indexed == null ? s.indexed : indexed,
      zAtTarget: zAtTarget == null ? s.zAtTarget : zAtTarget,
      doorClosed: doorClosed == null ? s.doorClosed : doorClosed,
      pocketOccupied: pocketOccupied == null ? s.pocketOccupied : pocketOccupied
    };

  /** Steps from the loaded tool to `next`. */
  public function plan(next:String):Array<TurretStep> {
    if (!pocketOf.exists(next)) throw 'Unknown tool $next';
    if (next == loaded) return [];
    var home = pocket(loaded), target = pocket(next), n = turret.pockets;
    var steps = (target - home + n) % n, pocketsTurned:Float = Math.min(steps, n - steps);
    var index = turret.indexFor(target), pullOut = -exchangeZ;
    var door = require("door open", s -> s.doorClosed, s -> withSignals(s, null, null, null, null, null, null, null,
      null, null, null, true), s -> withSignals(s, null, null, null, null, null, null, null, null, null, null, false));
    var stopped = require("spindle turning", s -> s.spindleStopped, s -> withSignals(s, true),
      s -> withSignals(s, false));
    var oriented = require("spindle not oriented", s -> s.oriented, s -> withSignals(s, null, true),
      s -> withSignals(s, null, false));
    var air = require("air pressure low", s -> s.airPa >= MIN_AIR, s -> withSignals(s, null, null, MIN_AIR + 100000),
      s -> withSignals(s, null, null, MIN_AIR - 100000));
    var atZ = require("Z not at target", s -> s.zAtTarget, s -> withSignals(s, null, null, null, null, null, null, null,
      null, null, true), s -> withSignals(s, null, null, null, null, null, null, null, null, null, false));
    var homeFree = require("home pocket occupied", s -> !s.pocketOccupied[home], s -> {
      var occ = s.pocketOccupied.copy();
      occ[home] = false;
      return withSignals(s, null, null, null, null, null, null, null, null, null, null, null, occ);
    }, s -> {
      var occ = s.pocketOccupied.copy();
      occ[home] = true;
      return withSignals(s, null, null, null, null, null, null, null, null, null, null, null, occ);
    });
    var swungIn = require("turret not swung in", s -> s.swungIn, s -> withSignals(s, null, null, null, null, null, null,
      true), s -> withSignals(s, null, null, null, null, null, null, false));
    var released = require("drawbar not released", s -> s.released && !s.clamped,
      s -> withSignals(s, null, null, null, false, true), s -> withSignals(s, null, null, null, null, false));
    var returned = require("returned tool not in its pocket", s -> s.pocketOccupied[home], s -> {
      var occ = s.pocketOccupied.copy();
      occ[home] = true;
      return withSignals(s, null, null, null, null, null, null, null, null, null, null, null, occ);
    }, s -> {
      var occ = s.pocketOccupied.copy();
      occ[home] = false;
      return withSignals(s, null, null, null, null, null, null, null, null, null, null, null, occ);
    });
    var waiting = require("next tool missing", s -> s.pocketOccupied[target], s -> {
      var occ = s.pocketOccupied.copy();
      occ[target] = true;
      return withSignals(s, null, null, null, null, null, null, null, null, null, null, null, occ);
    }, s -> {
      var occ = s.pocketOccupied.copy();
      occ[target] = false;
      return withSignals(s, null, null, null, null, null, null, null, null, null, null, null, occ);
    });
    var indexed = require("turret not indexed", s -> s.indexed, s -> withSignals(s, null, null, null, null, null, null,
      null, null, true), s -> withSignals(s, null, null, null, null, null, null, null, null, false));
    var clamped = require("tool not clamped", s -> s.clamped && !s.released && s.toolPresent,
      s -> withSignals(s, null, null, null, true, false, true), s -> withSignals(s, null, null, null, false));
    var parked = require("turret not parked", s -> s.parked, s -> withSignals(s, null, null, null, null, null, null,
      null, true), s -> withSignals(s, null, null, null, null, null, null, null, false));
    return [
      {
        name: "stop and orient spindle",
        seconds: STOP_SECONDS + ORIENT_SECONDS,
        z: exchangeZ,
        swing: null,
        index: null,
        release: null,
        requires: [door]
      },
      {
        name: "swing turret in",
        seconds: SWING_SECONDS,
        z: null,
        swing: turret.swingAngle,
        index: null,
        release: null,
        requires: [door, stopped, oriented, atZ, homeFree, air]
      },
      {
        name: "release drawbar",
        seconds: DRAWBAR_SECONDS,
        z: null,
        swing: null,
        index: null,
        release: true,
        requires: [stopped, oriented, swungIn, air]
      },
      {
        name: "pull spindle off the tool",
        seconds: moveSeconds(pullOut, Z_RAPID, Z_ACCELERATION),
        z: 0,
        swing: null,
        index: null,
        release: null,
        requires: [released, swungIn]
      },
      // The index drive turns once a second (MillToolTurret's assumed limit).
      {
        name: 'index to pocket $target',
        seconds: pocketsTurned / n + INDEX_SETTLE_SECONDS,
        z: null,
        swing: null,
        index: index,
        release: null,
        requires: [atZ, returned, waiting, released]
      },
      {
        name: "lower onto the next tool",
        seconds: moveSeconds(pullOut, Z_RAPID, Z_ACCELERATION),
        z: exchangeZ,
        swing: null,
        index: null,
        release: null,
        requires: [indexed, swungIn]
      },
      {
        name: "clamp drawbar",
        seconds: DRAWBAR_SECONDS,
        z: null,
        swing: null,
        index: null,
        release: false,
        requires: [atZ, air]
      },
      {
        name: "swing turret out",
        seconds: SWING_SECONDS,
        z: null,
        swing: 0,
        index: null,
        release: null,
        requires: [clamped]
      },
      {name: "done", seconds: 0, z: null, swing: null, index: null, release: null, requires: [parked, clamped]}
    ];
  }

  /** The fault that stops `step`, or null. */
  public static function interlock(step:TurretStep, s:TurretSignals):Null<String> {
    for (r in step.requires) if (!r.ok(s)) return r.name;
    return null;
  }

  /** The spindle now carries `next`; its pocket stays reserved for it. */
  public function complete(next:String):Void {
    if (!pocketOf.exists(next)) throw 'Unknown tool $next';
    loaded = next;
  }
}
