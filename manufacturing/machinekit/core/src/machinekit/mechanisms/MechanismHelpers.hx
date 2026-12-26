package machinekit.mechanisms;

import componentkit.Blueprint.BlueprintFacet;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.Blueprint.BlueprintPose;
import std.expression.Value;
import std.units.Angle;
import std.units.Length;
import std.units.Mass;

/** Pure-data 3D vector for kernel-free mechanism kinematics and geometry layout. */
struct Vec3 {
  public final x:Float;
  public final y:Float;
  public final z:Float;

  public function add(other:Vec3):Vec3 return new Vec3(x + other.x, y + other.y, z + other.z);

  public function scale(s:Float):Vec3 return new Vec3(x * s, y * s, z * s);

  public function length():Float return Math.sqrt(x * x + y * y + z * z);

  public function normalized():Vec3 {
    final len = length();
    if (len < 1e-12) return new Vec3(0.0, 0.0, 1.0);
    return new Vec3(x / len, y / len, z / len);
  }
}

/** Pure-data rigid 3D frame (`origin` + orthonormal basis columns `ax`, `ay`, `az`). */
struct PoseFrame {
  public final origin:Vec3;
  public final ax:Vec3;
  public final ay:Vec3;
  public final az:Vec3;

  public static function identity():PoseFrame {
    return new PoseFrame(new Vec3(0.0, 0.0, 0.0), new Vec3(1.0, 0.0, 0.0), new Vec3(0.0, 1.0, 0.0),
      new Vec3(0.0, 0.0, 1.0));
  }

  public function translateLocal(dx:Float, dy:Float, dz:Float):PoseFrame {
    final nextOrigin = origin.add(ax.scale(dx)).add(ay.scale(dy)).add(az.scale(dz));
    return new PoseFrame(nextOrigin, ax, ay, az);
  }

  public function rotateLocalX(angle:Angle):PoseFrame {
    final c = angle.cos();
    final s = angle.sin();
    final ny = ay.scale(c).add(az.scale(s)).normalized();
    final nz = az.scale(c).add(ay.scale(-s)).normalized();
    return new PoseFrame(origin, ax, ny, nz);
  }

  public function rotateLocalY(angle:Angle):PoseFrame {
    final c = angle.cos();
    final s = angle.sin();
    final nx = ax.scale(c).add(az.scale(-s)).normalized();
    final nz = az.scale(c).add(ax.scale(s)).normalized();
    return new PoseFrame(origin, nx, ay, nz);
  }

  public function rotateLocalZ(angle:Angle):PoseFrame {
    final c = angle.cos();
    final s = angle.sin();
    final nx = ax.scale(c).add(ay.scale(s)).normalized();
    final ny = ay.scale(c).add(ax.scale(-s)).normalized();
    return new PoseFrame(origin, nx, ny, az);
  }

  public function toBlueprintPose():BlueprintPose {
    return new BlueprintPose(MechanismHelpers.round3(origin.x), MechanismHelpers.round3(origin.y),
      MechanismHelpers.round3(origin.z), MechanismHelpers.round6(ax.x), MechanismHelpers.round6(ax.y),
      MechanismHelpers.round6(ax.z), MechanismHelpers.round6(ay.x), MechanismHelpers.round6(ay.y),
      MechanismHelpers.round6(ay.z), MechanismHelpers.round6(az.x), MechanismHelpers.round6(az.y),
      MechanismHelpers.round6(az.z));
  }
}

/** Shared pure-data helpers for `machinekit.mechanisms` blueprints. */
class MechanismHelpers {
  public static function round3(value:Float):Float return Math.fround(value * 1000.0) / 1000.0;

  public static function round6(value:Float):Float return Math.fround(value * 1000000.0) / 1000000.0;

  public static function clamp(value:Float, lo:Float, hi:Float):Float {
    if (value < lo) return lo;
    if (value > hi) return hi;
    return value;
  }

  public static function readNumber(inputs:Map<String, Value>, key:String, fallback:Float):Float {
    if (inputs.get(key) is Number(n, _)) return n;
    return fallback;
  }

  public static function readInt(inputs:Map<String, Value>, key:String, fallback:Int):Int {
    if (inputs.get(key) is Number(n, _)) return Math.round(n);
    return fallback;
  }

  public static function readText(inputs:Map<String, Value>, key:String, fallback:String):String {
    if (inputs.get(key) is Text(s)) return s;
    return fallback;
  }

  public static function readBool(inputs:Map<String, Value>, key:String, fallback:Bool):Bool {
    if (inputs.get(key) is Boolean(b)) return b;
    return fallback;
  }

  /** Box centred in X and Y around `(ox, oy)` and extending in Z from `oz` to `oz + z`. */
  public static function boxFeature(id:String, x:Float, y:Float, z:Float, ox:Float = 0.0, oy:Float = 0.0,
      oz:Float = 0.0):BlueprintFeature {
    return new BlueprintFeature(id, "box", [
      "x" => Number(round3(x), Length.DIMENSION),
      "y" => Number(round3(y), Length.DIMENSION),
      "z" => Number(round3(z), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "oz" => Number(round3(oz), Length.DIMENSION)
    ]);
  }

  /** Cylinder along unit `axis` from station `from` to `from + length` starting at `(ox, oy, oz)`. */
  public static function cylinderFeature(id:String, diameter:Float, length:Float, ox:Float, oy:Float, oz:Float,
      ax:Float, ay:Float, az:Float, from:Float = 0.0):BlueprintFeature {
    return new BlueprintFeature(id, "cylinder", [
      "diameter" => Number(round3(diameter), Length.DIMENSION),
      "from" => Number(round3(from), Length.DIMENSION),
      "length" => Number(round3(length), Length.DIMENSION),
      "ox" => Number(round3(ox), Length.DIMENSION),
      "oy" => Number(round3(oy), Length.DIMENSION),
      "oz" => Number(round3(oz), Length.DIMENSION),
      "axis" => List([
        Number(round6(ax), ""),
        Number(round6(ay), ""),
        Number(round6(az), "")
      ])
    ]);
  }

  /** Pose whose local +Z axis points along +X. */
  public static function poseFacingPosX(ox:Float, oy:Float, oz:Float):BlueprintPose
    return new BlueprintPose(round3(ox), round3(oy), round3(oz), 0.0, 0.0, -1.0, 0.0, 1.0, 0.0, 1.0, 0.0, 0.0);

  /** Pose whose local +Z axis points along -X. */
  public static function poseFacingNegX(ox:Float, oy:Float, oz:Float):BlueprintPose
    return new BlueprintPose(round3(ox), round3(oy), round3(oz), 0.0, 0.0, 1.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0);

  /** Pose whose local +Z axis points along +Y. */
  public static function poseFacingPosY(ox:Float, oy:Float, oz:Float):BlueprintPose
    return new BlueprintPose(round3(ox), round3(oy), round3(oz), 1.0, 0.0, 0.0, 0.0, 0.0, -1.0, 0.0, 1.0, 0.0);

  /** Pose whose local +Z axis points along -Y. */
  public static function poseFacingNegY(ox:Float, oy:Float, oz:Float):BlueprintPose
    return new BlueprintPose(round3(ox), round3(oy), round3(oz), 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0);

  /** Pose whose local +Z axis points along -Z. */
  public static function poseFacingNegZ(ox:Float, oy:Float, oz:Float):BlueprintPose
    return new BlueprintPose(round3(ox), round3(oy), round3(oz), 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0);

  /** Single structured BOM line item value. */
  public static function bomItem(partNumber:String, description:String, quantity:Int,
      unit:String = "ea"):Value {
    return Record([
      "partNumber" => Text(partNumber),
      "description" => Text(description),
      "quantity" => Number(quantity * 1.0, ""),
      "unit" => Text(unit)
    ]);
  }

  /** Standard purchasing + BOM facets attached to every mechanism blueprint. */
  public static function purchasingAndBomFacets(sku:String, description:String, policy:String, manufacturer:String,
      mass:Mass, items:Array<Value>):Array<BlueprintFacet> {
    return [
      new BlueprintFacet("machinekit.purchasing", [
        "policy" => Text(policy),
        "manufacturer" => Text(manufacturer),
        "partNumber" => Text(sku),
        "sku" => Text(sku),
        "description" => Text(description),
        "mass" => Number(round3(mass.toKg()), Mass.DIMENSION),
        "bomItemCount" => Number(items.length * 1.0, "")
      ]),
      new BlueprintFacet("machinekit.bom", [
        "sku" => Text(sku),
        "items" => List(items)
      ])
    ];
  }
}
