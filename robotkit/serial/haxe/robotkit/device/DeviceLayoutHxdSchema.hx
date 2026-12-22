package robotkit.device;

import std.document.Block;
import std.schema.BlockHeader;
import std.schema.Quantity;
import std.schema.Schema;
import std.text.StringBuilder;

struct HxdDeviceAxis {
  public final header:BlockHeader;
  public final channel:Null<Int>;
  public final actuator:String;
  public final direction:Int;
  public final direction_setup_ticks:Null<Int>;
  public final direction_setup_time:Null<Quantity>;
  public final skew_bound:Null<Quantity>;
}

struct HxdDeviceEncoder {
  public final header:BlockHeader;
  public final actuator:String;
  public final counts_per_rev:Null<Int>;
  public final sample_rate:Null<Quantity>;
  public final pin_a:Null<String>;
  public final pin_b:Null<String>;
}

struct HxdDeviceInput {
  public final header:BlockHeader;
  public final index:Null<Int>;
  public final switch_id:Null<String>;
  public final actuator:String;
  public final active_high:Bool;
  public final pin:String;
  public final debounce:Null<Quantity>;
}

struct HxdDeviceBoard {
  public final header:BlockHeader;
  public final step_tick_rate:Null<Quantity>;
  public final transport:Null<String>;
  public final axis:Array<HxdDeviceAxis>;
  public final encoder:Array<HxdDeviceEncoder>;
  public final input:Array<HxdDeviceInput>;
}

struct HxdDeviceLayout {
  public final header:BlockHeader;
  public final version:Int;
  public final step_tick_rate:Null<Quantity>;
  public final board:Array<HxdDeviceBoard>;
}

/** Embedded device layout schema loader and fixed 2-segment block path mapping. */
class DeviceLayoutHxdSchema {
  static var cachedSchema:Null<Schema> = null;

  /** Raw embedded HXD schema source for RobotKit serial device layouts. */
  public static function source():String return Embed.text("../../../schemas/device_layout.schema.hxd");

  /** Parse and return the canonical device layout HXD schema. */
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
