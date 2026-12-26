package machinekit.facets;

import componentkit.Blueprint.BlueprintFacet;
import componentkit.Blueprint.BlueprintPose;
import std.expression.Value;
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Area;
import std.units.Current;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Pressure;
import std.units.Speed;
import std.units.Torque;
import std.units.Voltage;

/**
 * Pure-data encoding and decoding helpers for MachineKit `BlueprintFacet` payloads.
 *
 * Keeps all physical quantities canonically encoded as `std.expression.Value` records/numbers
 * so facets serialize deterministically, hash cleanly via `BlueprintHash`, and round-trip on
 * both Host and Wasm targets with zero native CAD dependency.
 */
class FacetCodec {
  public static function round3(value:Float):Float return Math.fround(value * 1000.0) / 1000.0;

  public static function round6(value:Float):Float return Math.fround(value * 1000000.0) / 1000000.0;

  public static function requireKind(facet:BlueprintFacet, expectedKind:String):Result<Void, String> {
    if (facet.kind != expectedKind) return Err('Expected facet kind "$expectedKind", got "${facet.kind}"');
    return Ok();
  }

  public static function requireText(fields:Map<String, Value>, key:String):Result<String, String> {
    return switch fields.get(key) {
      case Text(s): Ok(s);
      case null: Err('Missing required text field "$key"');
      default: Err('Expected text field "$key"');
    };
  }

  public static function optionalText(fields:Map<String, Value>, key:String):Result<Null<String>, String> {
    return switch fields.get(key) {
      case null, Nil: Ok(null);
      case Text(s): Ok(s);
      default: Err('Expected optional text field "$key"');
    };
  }

  public static function requireBool(fields:Map<String, Value>, key:String):Result<Bool, String> {
    return switch fields.get(key) {
      case Boolean(b): Ok(b);
      case null: Err('Missing required bool field "$key"');
      default: Err('Expected bool field "$key"');
    };
  }

  public static function optionalBool(fields:Map<String, Value>, key:String, fallback:Bool):Result<Bool, String> {
    return switch fields.get(key) {
      case null, Nil: Ok(fallback);
      case Boolean(b): Ok(b);
      default: Err('Expected optional bool field "$key"');
    };
  }

  public static function requireNumber(fields:Map<String, Value>, key:String):Result<Float, String> {
    return switch fields.get(key) {
      case Number(n, _) if (Math.isFinite(n)): Ok(n);
      case Number(_, _): Err('Field "$key" must be finite');
      case null: Err('Missing required numeric field "$key"');
      default: Err('Expected numeric field "$key"');
    };
  }

  public static function optionalNumber(fields:Map<String, Value>, key:String):Result<Null<Float>, String> {
    return switch fields.get(key) {
      case null, Nil: Ok(null);
      case Number(n, _) if (Math.isFinite(n)): Ok(n);
      case Number(_, _): Err('Field "$key" must be finite');
      default: Err('Expected optional numeric field "$key"');
    };
  }

  public static function requireList(fields:Map<String, Value>, key:String):Result<Array<Value>, String> {
    return switch fields.get(key) {
      case List(items): Ok(items);
      case null: Err('Missing required list field "$key"');
      default: Err('Expected list field "$key"');
    };
  }

  public static function optionalList(fields:Map<String, Value>, key:String):Result<Null<Array<Value>>, String> {
    return switch fields.get(key) {
      case null, Nil: Ok(null);
      case List(items): Ok(items);
      default: Err('Expected optional list field "$key"');
    };
  }

  public static function requireRecord(fields:Map<String, Value>, key:String):Result<Map<String, Value>, String> {
    return switch fields.get(key) {
      case Record(map): Ok(map);
      case null: Err('Missing required record field "$key"');
      default: Err('Expected record field "$key"');
    };
  }

  public static function optionalRecord(fields:Map<String, Value>,
      key:String):Result<Null<Map<String, Value>>, String> {
    return switch fields.get(key) {
      case null, Nil: Ok(null);
      case Record(map): Ok(map);
      default: Err('Expected optional record field "$key"');
    };
  }

  // --- Physical quantity encoders (canonical MachineKit wire units: mm, mm2, deg, W, Nm, rpm, V, A, kPa, m/s, N, kg) ---

  public static function lengthValue(v:Length):Value return Number(round6(v.toMm()), Length.DIMENSION);

  public static function angleValue(v:Angle):Value return Number(round6(v.toDeg()), Angle.DIMENSION);

  public static function areaValue(v:Area):Value return Number(round6(v.toMm2()), Area.DIMENSION);

  public static function powerValue(v:Power):Value return Number(round3(v.toWatts()), Power.DIMENSION);

  public static function torqueValue(v:Torque):Value return Number(round3(v.toNm()), Torque.DIMENSION);

  public static function rpmValue(v:AngularVelocity, dimension:String = "angular-velocity"):Value
    return Number(round3(v.toRpm()), dimension);

  public static function voltageValue(v:Voltage):Value return Number(round3(v.toVolts()), Voltage.DIMENSION);

  public static function currentValue(v:Current):Value return Number(round3(v.toAmps()), Current.DIMENSION);

  public static function pressureValue(v:Pressure):Value return Number(round3(v.toKpa()), Pressure.DIMENSION);

  public static function speedValue(v:Speed):Value return Number(round6(v.toMps()), Speed.DIMENSION);

  public static function forceValue(v:Force):Value return Number(round3(v.toN()), Force.DIMENSION);

  public static function massValue(v:Mass):Value return Number(round6(v.toKg()), Mass.DIMENSION);

  // --- Physical quantity decoders ---

  public static function requireLength(fields:Map<String, Value>, key:String):Result<Length, String>
    return Ok(Length.mm(try requireNumber(fields, key)));

  public static function optionalLength(fields:Map<String, Value>, key:String):Result<Null<Length>, String> {
    final n = try optionalNumber(fields, key);
    return Ok(n == null ? null : Length.mm(n));
  }

  public static function requireArea(fields:Map<String, Value>, key:String):Result<Area, String>
    return Ok(Area.mm2(try requireNumber(fields, key)));

  public static function optionalArea(fields:Map<String, Value>, key:String):Result<Null<Area>, String> {
    final n = try optionalNumber(fields, key);
    return Ok(n == null ? null : Area.mm2(n));
  }

  public static function requirePower(fields:Map<String, Value>, key:String):Result<Power, String>
    return Ok(Power.watts(try requireNumber(fields, key)));

  public static function requireTorque(fields:Map<String, Value>, key:String):Result<Torque, String>
    return Ok(Torque.nm(try requireNumber(fields, key)));

  public static function optionalTorque(fields:Map<String, Value>, key:String):Result<Null<Torque>, String> {
    final n = try optionalNumber(fields, key);
    return Ok(n == null ? null : Torque.nm(n));
  }

  public static function requireRpm(fields:Map<String, Value>, key:String):Result<AngularVelocity, String>
    return Ok(AngularVelocity.rpm(try requireNumber(fields, key)));

  public static function optionalRpm(fields:Map<String, Value>, key:String):Result<Null<AngularVelocity>, String> {
    final n = try optionalNumber(fields, key);
    return Ok(n == null ? null : AngularVelocity.rpm(n));
  }

  public static function requireVoltage(fields:Map<String, Value>, key:String):Result<Voltage, String>
    return Ok(Voltage.volts(try requireNumber(fields, key)));

  public static function optionalVoltage(fields:Map<String, Value>, key:String):Result<Null<Voltage>, String> {
    final n = try optionalNumber(fields, key);
    return Ok(n == null ? null : Voltage.volts(n));
  }

  public static function requireCurrent(fields:Map<String, Value>, key:String):Result<Current, String>
    return Ok(Current.amps(try requireNumber(fields, key)));

  public static function optionalCurrent(fields:Map<String, Value>, key:String):Result<Null<Current>, String> {
    final n = try optionalNumber(fields, key);
    return Ok(n == null ? null : Current.amps(n));
  }

  public static function optionalPressure(fields:Map<String, Value>, key:String):Result<Null<Pressure>, String> {
    final n = try optionalNumber(fields, key);
    return Ok(n == null ? null : Pressure.kpa(n));
  }

  public static function requireSpeed(fields:Map<String, Value>, key:String):Result<Speed, String>
    return Ok(Speed.mps(try requireNumber(fields, key)));

  // --- BlueprintPose encoding / decoding ---

  public static function encodePose(pose:BlueprintPose):Value {
    return Record([
      "ox" => Number(round6(pose.ox), Length.DIMENSION),
      "oy" => Number(round6(pose.oy), Length.DIMENSION),
      "oz" => Number(round6(pose.oz), Length.DIMENSION),
      "xx" => Number(round6(pose.xx), ""),
      "xy" => Number(round6(pose.xy), ""),
      "xz" => Number(round6(pose.xz), ""),
      "yx" => Number(round6(pose.yx), ""),
      "yy" => Number(round6(pose.yy), ""),
      "yz" => Number(round6(pose.yz), ""),
      "zx" => Number(round6(pose.zx), ""),
      "zy" => Number(round6(pose.zy), ""),
      "zz" => Number(round6(pose.zz), "")
    ]);
  }

  public static function decodePose(fields:Map<String, Value>, key:String):Result<BlueprintPose, String> {
    final map = try requireRecord(fields, key);
    final pose = new BlueprintPose(try requireNumber(map, "ox"), try requireNumber(map, "oy"),
      try requireNumber(map, "oz"), try requireNumber(map, "xx"), try requireNumber(map, "xy"),
      try requireNumber(map, "xz"), try requireNumber(map, "yx"), try requireNumber(map, "yy"),
      try requireNumber(map, "yz"), try requireNumber(map, "zx"), try requireNumber(map, "zy"),
      try requireNumber(map, "zz"));
    if (!pose.isValid()) return Err('Field "$key" contains an invalid pose');
    return Ok(pose);
  }
}
