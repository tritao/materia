package bimkit;

import std.document.Block;
import std.schema.BlockHeader;
import std.schema.Quantity;
import std.schema.Schema;
import std.text.StringBuilder;

struct HxdLevel {
  public final header:BlockHeader;
  public final elevation:Quantity;
}

struct HxdWindowType {
  public final header:BlockHeader;
  public final width:Quantity;
  public final height:Quantity;
  public final frame_thickness:Quantity;
  public final depth:Quantity;
}

struct HxdDoorType {
  public final header:BlockHeader;
  public final width:Quantity;
  public final height:Quantity;
  public final depth:Quantity;
}

struct HxdSpace {
  public final header:BlockHeader;
  public final global_id:Null<String>;
}

struct HxdWindow {
  public final header:BlockHeader;
  public final type:String;
  public final along:Quantity;
  public final sill:Quantity;
  public final width:Null<Quantity>;
  public final height:Null<Quantity>;
  public final frame_thickness:Null<Quantity>;
  public final global_id:Null<String>;
}

struct HxdDoor {
  public final header:BlockHeader;
  public final type:String;
  public final along:Quantity;
  public final sill:Quantity;
  public final width:Null<Quantity>;
  public final height:Null<Quantity>;
  public final global_id:Null<String>;
}

struct HxdFixture {
  public final header:BlockHeader;
  public final category:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final rotation:Quantity;
  public final global_id:Null<String>;
}

struct HxdWall {
  public final header:BlockHeader;
  public final length:Quantity;
  public final thickness:Quantity;
  public final height:Null<Quantity>;
  public final base_level:Null<String>;
  public final top_level:Null<String>;
  public final base_offset:Quantity;
  public final top_offset:Quantity;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final rotation:Quantity;
  public final load_bearing:Null<Bool>;
  public final global_id:Null<String>;
  public final window:Array<HxdWindow>;
  public final door:Array<HxdDoor>;
  public final fixture:Array<HxdFixture>;
}

struct HxdSlab {
  public final header:BlockHeader;
  public final width:Quantity;
  public final depth:Quantity;
  public final thickness:Quantity;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final global_id:Null<String>;
}

struct HxdRoof {
  public final header:BlockHeader;
  public final width:Quantity;
  public final depth:Quantity;
  public final thickness:Quantity;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final pitch:Quantity;
  public final global_id:Null<String>;
}

struct HxdStorey {
  public final header:BlockHeader;
  public final base_level:Null<String>;
  public final top_level:Null<String>;
  public final global_id:Null<String>;
  public final space:Array<HxdSpace>;
  public final wall:Array<HxdWall>;
  public final slab:Array<HxdSlab>;
  public final roof:Array<HxdRoof>;
  public final fixture:Array<HxdFixture>;
}

struct HxdBuilding {
  public final header:BlockHeader;
  public final global_id:Null<String>;
  public final level:Array<HxdLevel>;
  public final window_type:Array<HxdWindowType>;
  public final door_type:Array<HxdDoorType>;
  public final storey:Array<HxdStorey>;
  public final roof:Array<HxdRoof>;
}

struct HxdSite {
  public final header:BlockHeader;
  public final global_id:Null<String>;
  public final building:Array<HxdBuilding>;
}

struct HxdFacility {
  public final header:BlockHeader;
  public final global_id:Null<String>;
  public final site:Array<HxdSite>;
}

/** Embedded BIM facility schema loader and fixed 2-segment block path mapping. */
class BimHxdSchema {
  static var cachedSchema:Null<Schema> = null;

  /** Raw embedded HXD schema source for BIM facilities. */
  public static function source():String return Embed.text("../../../schemas/facility.schema.hxd");

  /** Parse and return the canonical BIM facility schema. */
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
