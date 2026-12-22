package robotkit.policy;

import std.document.Block;
import std.schema.BlockHeader;
import std.schema.Quantity;
import std.schema.Schema;
import std.text.StringBuilder;

struct HxdPolicyProvenance {
  public final header:BlockHeader;
  public final value:String;
}

struct HxdPolicyJoint {
  public final header:BlockHeader;
  public final id:Null<String>;
  public final default_pose:Quantity;
  public final kp:Quantity;
  public final kd:Quantity;
}

struct HxdPolicyObservation {
  public final header:BlockHeader;
  public final term:Null<String>;
  public final scale:Null<Array<Float>>;
  public final period:Null<Quantity>;
}

struct HxdPolicyIo {
  public final header:BlockHeader;
  public final observation:String;
  public final action:String;
}

struct HxdPolicyRecurrent {
  public final header:BlockHeader;
  public final input:String;
  public final output:String;
}

struct HxdPolicyImu {
  public final header:BlockHeader;
  public final link:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final rotation:Array<Float>;
}

struct HxdPolicyHoldPose {
  public final header:BlockHeader;
  public final id:Null<String>;
  public final angle:Quantity;
}

struct HxdPolicyHold {
  public final header:BlockHeader;
  public final kp:Quantity;
  public final kd:Quantity;
  public final hold_pose:Array<HxdPolicyHoldPose>;
}

struct HxdPolicyCommand {
  public final header:BlockHeader;
  public final max_vx:Quantity;
  public final max_vy:Quantity;
  public final max_wz:Quantity;
  public final accel_vx:Quantity;
  public final accel_vy:Quantity;
  public final accel_wz:Quantity;
}

struct HxdPolicy {
  public final header:BlockHeader;
  public final version:Int;
  public final model:String;
  public final control_period:Null<Quantity>;
  public final control_rate:Null<Quantity>;
  public final history_length:Int;
  public final action_scale:Float;
  public final provenance:Array<HxdPolicyProvenance>;
  public final joint:Array<HxdPolicyJoint>;
  public final observation:Array<HxdPolicyObservation>;
  public final io:Array<HxdPolicyIo>;
  public final recurrent:Array<HxdPolicyRecurrent>;
  public final imu:Array<HxdPolicyImu>;
  public final hold:Array<HxdPolicyHold>;
  public final command:Array<HxdPolicyCommand>;
}

/** Embedded policy schema loader and fixed 2-segment block path mapping. */
class PolicySpecHxdSchema {
  static var cachedSchema:Null<Schema> = null;

  /** Raw embedded HXD schema source for RobotKit learned policies. */
  public static function source():String return Embed.text("../../../schemas/policy.schema.hxd");

  /** Parse and return the canonical policy HXD schema. */
  public static function load():Result<Schema, String> {
    final existing = cachedSchema;
    if (existing != null) return Ok(existing);
    final parsed = Schema.parse(source());
    switch parsed {
      case Ok(schema):
        cachedSchema = schema;
        return Ok(schema);
      case Err(error):
        return Err(error);
    }
  }

  /** Fixed 2-segment `<kind>.<slug>` path so Rename and Move rewrite references losslessly. */
  public static function blockPath(block:Block):String {
    final label = block.labels.length > 0 ? block.labels[0] : (block.id ?? block.kind);
    return block.kind + "." + slug(label);
  }

  /** Normalize a human-readable block label to a valid HXD identifier segment. */
  public static function slug(label:String):String {
    final lower = label.toLowerCase();
    final out = new StringBuilder();
    var lastUnderscore = true;
    for (unit in lower.utf16Units()) {
      final isLetter = unit >= 97 && unit <= 122;
      final isDigit = unit >= 48 && unit <= 57;
      if (isLetter || isDigit) {
        if (out.length == 0 && isDigit) out.append("_");
        out.appendChar(unit);
        lastUnderscore = false;
      } else if (!lastUnderscore) {
        out.appendChar(95);
        lastUnderscore = true;
      }
    }
    var result = out.toString();
    while (result.endsWith("_")) result = result.substring(0, result.length - 1);
    return result.length == 0 ? "_" : result;
  }
}
