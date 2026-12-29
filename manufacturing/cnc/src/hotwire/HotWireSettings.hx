package materia.cnc.hotwire;

import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSet;
import std.collections.ReadonlyArray;

typedef HotWireSettingsOptions = {
  ?letters:Array<String>,
  ?wires:WireSet,
  ?powerScale:HotWirePowerScale,
  ?grblDwellMillis:Int,
  ?marlin:MarlinFoamSettings,
  ?cvTolerance:Float
}

/**
  Four linear tower coordinates, in metres. Guide origins are their actual
  machine XYZ at zero axis coordinates, not work offsets. Mach3 A/B/C must
  be configured linear. Dwell P units and S mapping are explicit settings.
 **/
class HotWireSettings {
  public final frame:WireFrame;
  public final wires:WireSet;
  public final powerScale:HotWirePowerScale;
  public final grblDwellMillis:Int;
  public final marlin:Null<MarlinFoamSettings>;
  /**
    How far Mach3's constant velocity mode (G64) may leave a corner, metres: its configured CV distance tolerance. Its
    G64 has no P word to state one. Null when the mode is not set up, so every corner is an exact stop.
   **/
  public final cvTolerance:Null<Float>;
  final letters:Array<String>;
  final offsets:Map<Int, Array<Float>> = Map();

  public function new(public final flavour:HotWireFlavour,
      public final left:Vec3,
      public final right:Vec3,
      public final fullScaleS:Float,
      public final fullScaleWatts:Float,
      public final dwellPSeconds:Float,
      ?options:HotWireSettingsOptions) {
    final letters = options?.letters;
    final wires = options?.wires;
    final powerScale = options?.powerScale ?? Voltage;
    final grblDwellMillis = options?.grblDwellMillis ?? 50;
    final marlin = options?.marlin;
    final cvTolerance = options?.cvTolerance;
    for (value in [left.x, left.y, left.z, right.x, right.y, right.z, fullScaleS, fullScaleWatts, dwellPSeconds]) {
      if (!Math.isFinite(value)) throw "Hot-wire controller settings must be finite";
    }
    if (left.y >= right.y || fullScaleS <= 0 || fullScaleWatts <= 0 || dwellPSeconds <= 0)
      throw "Hot-wire controller needs ordered guide planes and positive output/dwell scales";
    if ((flavour == MarlinFoam) != (marlin != null)) throw "Marlin foam requires explicit firmware settings";
    if (marlin != null && marlin.startupS > fullScaleS) throw "Marlin startup S exceeds the configured output range";
    this.powerScale = powerScale;
    this.grblDwellMillis = grblDwellMillis;
    this.marlin = marlin;
    if (cvTolerance != null && (flavour != Mach3 || !Math.isFinite(cvTolerance) || cvTolerance <= 0))
      throw "Only Mach3 has a configured CV distance tolerance, and it must be positive";
    this.cvTolerance = cvTolerance;
    if (flavour == MarlinFoam && dwellPSeconds != 0.001) throw "Marlin G4 P uses milliseconds";
    if (flavour != Mach3 && flavour != MarlinFoam && dwellPSeconds != 1)
      throw "This controller's G4 P uses seconds";
    if (flavour == Mach3 && dwellPSeconds != 1 && dwellPSeconds != 0.001)
      throw "Mach3 G4 P must match its seconds or milliseconds configuration";
    if (grblDwellMillis < 1 || grblDwellMillis > 255)
      throw "grblHAL dwell tick must match its 1-255 ms build setting";
    this.letters = if (letters == null)(if (flavour == Mach3) ["X", "Y", "Z", "A"] else ["X", "Y", "U", "V"])
      else letters.copy();
    final used = Map<String, Bool>();
    if (this.letters.length != 4) throw "Hot-wire controller needs four linear axis letters";
    for (letter in this.letters) {
      final key = canonicalLetter(flavour, letter);
      if (letter.byteLength() != 1 || !"XYZABCUVW".contains(letter) || used.exists(key))
        throw "Hot-wire controller needs four distinct canonical axis letters";
      if ((flavour == LinuxCnc || flavour == FluidNc) && "ABC".contains(letter))
        throw "This hot-wire controller needs linear XYZ/UVW tower letters";
      used.set(key, true);
    }
    if (flavour == MarlinFoam
      && (this.letters[0] != "X" || this.letters[1] != "Y" || !"ABCUVW".contains(this.letters[2])
      || !"BCUVW".contains(this.letters[3]))) {
      throw "Marlin foam maps XY and the configured nonrotating I/J axis names";
    }
    frame = WireFrame(Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(0, 0, -1), left.y, right.y);
    this.wires = wires ?? WireSet.single();
    for (code in 54...60) offsets.set(code, [0.0, 0.0, 0.0, 0.0]);
  }

  public function axisLetters():ReadonlyArray<String> return letters;

  /**
    Without a qualified exact-path mode, drain the planner after each
    motion. Marlin's G61 restores coordinates; grbl's is compatibility-only.
   **/
  public function needsMotionFlush():Bool return flavour == GrblHal || flavour == FluidNc || flavour == MarlinFoam;

  // IEEE binary32, round-to-nearest/even. Keep controller arithmetic pure
  // Haxe: this runtime has no FPHelper float bit-cast functions.
  static function single(value:Float):Float {
    if (value == 0 || !Math.isFinite(value)) return value;
    final magnitude = Math.abs(value);
    final sign = value < 0 ? -1.0 : 1.0;
    if (magnitude >= Math.pow(2, 128) - Math.pow(2, 103)) return sign * Math.POSITIVE_INFINITY;
    var exponent = Math.floor(Math.log(magnitude) / Math.log(2));
    while (magnitude < Math.pow(2, exponent)) exponent--;
    while (magnitude >= Math.pow(2, exponent + 1)) exponent++;
    final step = Math.pow(2, Math.max(-149, exponent - 23));
    final scaled = magnitude / step;
    final lower = Math.floor(scaled);
    final fraction = scaled - lower;
    final rounded = lower + ((fraction > 0.5 || (fraction == 0.5 && lower % 2 != 0)) ? 1 : 0);
    return sign * rounded * step;
  }

  /** Firmware dwell quantization, excluding time draining queued motion. */
  public function dwellSeconds(p:Float):Float {
    if (!Math.isFinite(p) || p < 0 || !Math.isFinite(p * dwellPSeconds))
      throw "Dwell P must be finite and nonnegative";
    if (flavour == MarlinFoam) {
      if (p > 2147483647) throw "Marlin dwell exceeds the portable millisecond timer range";
      return Math.ffloor(p) / 1000;
    }
    if (flavour == FluidNc) {
      final milliseconds = single(single(p) * 1000);
      if (!Math.isFinite(milliseconds) || milliseconds > 2147483647)
        throw "FluidNC dwell exceeds its signed millisecond range";
      return Math.ffloor(milliseconds) / 1000;
    }
    if (flavour == GrblHal) {
      final ticks = Math.ceil(single(single(1000.0 / grblDwellMillis) * single(p)));
      if (!Math.isFinite(ticks) || ticks > 65534) throw "grblHAL dwell exceeds the portable tick counter range";
      return ticks * grblDwellMillis / 1000;
    }
    return p * dwellPSeconds;
  }

  public function marlinDwellSeconds(s:Float):Float {
    final milliseconds = single(single(s) * 1000);
    if (!Math.isFinite(milliseconds) || milliseconds < 0 || milliseconds > 2147483647)
      throw "Marlin dwell exceeds its millisecond timer range";
    return Math.ffloor(milliseconds) / 1000;
  }

  public function canonical(letter:String):String return canonicalLetter(flavour, letter);

  static function canonicalLetter(flavour:HotWireFlavour, letter:String):String return flavour == Mach3
    ? switch letter {
      case "U":
        "A";
      case "V":
        "B";
      case "W":
        "C";
      case _:
        letter;
    } : letter;

  public function axisIndex(letter:String):Int {
    final key = canonical(letter);
    for (i in 0...4) {
      if (canonical(letters[i]) == key) return i;
    }
    return -1;
  }

  public function setWorkOffset(code:Int, q:Array<Float>):Void {
    if (flavour == MarlinFoam) throw "This Marlin foam contract uses native coordinates without CNC work offsets";
    if (code < 54 || code > 59) throw "Hot-wire work offset needs G54-G59";
    requireAxes(q);
    offsets.set(code, q.copy());
  }

  public function workOffset(code:Int):ReadonlyArray<Float> {
    final q = offsets.get(code);
    if (q == null) throw "Hot-wire work offset needs G54-G59";
    return q;
  }

  public function power(s:Float):Float {
    if (!Math.isFinite(s) || s < 0 || s > fullScaleS) throw "S is outside the configured hot-wire output range";
    final fraction = s / fullScaleS;
    return fullScaleWatts * (powerScale == Voltage ? fraction * fraction : fraction);
  }

  public function sForPower(watts:Float):Float {
    if (!Math.isFinite(watts) || watts < 0 || watts > fullScaleWatts)
      throw "Wire power exceeds the configured S range";
    final fraction = watts / fullScaleWatts;
    return fullScaleS * (powerScale == Voltage ? Math.sqrt(fraction) : fraction);
  }

  public function geometry(from:Array<Float>, to:Array<Float>):PathGeometry {
    requireAxes(from);
    requireAxes(to);
    function at(q:Array<Float>, guide:Vec3, index:Int):Vec3 return frame.local(Vec3(guide.x + q[index],
      guide.y,
      guide.z + q[index + 1]));
    return Ruled(Line(at(from, left, 0), at(to, left, 0)), Line(at(from, right, 2), at(to, right, 2)));
  }

  /** Controller G94 distance, before acceleration and installed drive limits. */
  public function feedDistance(from:Array<Float>, to:Array<Float>):Float {
    if (flavour == MarlinFoam) {
      return Math.max(Math.sqrt(Math.pow(to[0] - from[0], 2) + Math.pow(to[1] - from[1], 2)),
        Math.sqrt(Math.pow(to[2] - from[2], 2) + Math.pow(to[3] - from[3], 2)));
    }
    var primary = 0.0;
    var secondary = 0.0;
    for (i in 0...4) {
      final squared = Math.pow(to[i] - from[i], 2);
      final letter = canonical(letters[i]);
      if (flavour != LinuxCnc || "XYZ".contains(letter)) primary += squared;
      else secondary += squared;
    }
    return Math.sqrt(primary > 0 ? primary : secondary);
  }

  public static function requireAxes(q:Array<Float>):Void {
    if (q.length != 4) throw "Hot-wire position needs four tower coordinates";
    for (value in q) {
      if (!Math.isFinite(value)) throw "Hot-wire tower coordinates must be finite";
    }
  }
}
