package cadkit.parametric;

import materia.hxd.MateriaUnits;
import std.document.Block;
import std.schema.BlockHeader;
import std.schema.Quantity;
import std.schema.Schema;

struct HxdPartParam {
  public final header:BlockHeader;
  public final value:Null<Quantity>;
  public final number:Null<Float>;
  public final description:Null<String>;
}

struct HxdPartVertex {
  public final header:BlockHeader;
  public final u:Quantity;
  public final v:Quantity;
}

struct HxdPartSketch {
  public final header:BlockHeader;
  public final profile:String;
  public final width:Quantity;
  public final height:Quantity;
  public final radius:Quantity;
  public final plane:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final active:Bool;
}

struct HxdPartProfile {
  public final header:BlockHeader;
  public final plane:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final active:Bool;
  public final vertex:Array<HxdPartVertex>;
}

struct HxdPartBlock {
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final align:Array<String>;
  public final active:Bool;
}

struct HxdPartCylinder {
  public final header:BlockHeader;
  public final radius:Quantity;
  public final from:Quantity;
  public final to:Quantity;
  public final origin_x:Quantity;
  public final origin_y:Quantity;
  public final origin_z:Quantity;
  public final axis:Array<Float>;
  public final active:Bool;
}

struct HxdPartExtrude {
  public final header:BlockHeader;
  public final source:String;
  public final amount:Quantity;
  public final direction:Array<Float>;
  public final reversed:Bool;
  public final symmetric:Bool;
  public final active:Bool;
}

struct HxdPartRevolve {
  public final header:BlockHeader;
  public final source:String;
  public final angle:Quantity;
  public final origin_x:Quantity;
  public final origin_y:Quantity;
  public final origin_z:Quantity;
  public final axis:Array<Float>;
  public final active:Bool;
}

struct HxdPartHole {
  public final header:BlockHeader;
  public final target:String;
  public final style:String;
  public final mode:String;
  public final x:Quantity;
  public final y:Quantity;
  public final diameter:Quantity;
  public final depth:Quantity;
  public final recess_diameter:Quantity;
  public final recess_depth:Quantity;
  public final included_angle:Quantity;
  public final face_axis:Array<Float>;
  public final face_position:String;
  public final cut:Bool;
  public final active:Bool;
}

struct HxdPartFillet {
  public final header:BlockHeader;
  public final source:String;
  public final radius:Quantity;
  public final edge_geometry:Null<String>;
  public final edge_parallel:Null<Array<Float>>;
  public final edge_position:Null<String>;
  public final edge_axis:Null<Array<Float>>;
  public final expected_count:Null<Int>;
  public final active:Bool;
}

struct HxdPartChamfer {
  public final header:BlockHeader;
  public final source:String;
  public final distance:Quantity;
  public final edge_geometry:Null<String>;
  public final edge_parallel:Null<Array<Float>>;
  public final edge_position:Null<String>;
  public final edge_axis:Null<Array<Float>>;
  public final expected_count:Null<Int>;
  public final active:Bool;
}

struct HxdPartBoolean {
  public final header:BlockHeader;
  public final operation:String;
  public final first:String;
  public final second:String;
  public final active:Bool;
}

struct HxdPartBody {
  public final header:BlockHeader;
  public final output:Null<String>;
  public final active:Bool;
  public final sketch:Array<HxdPartSketch>;
  public final profile:Array<HxdPartProfile>;
  public final block:Array<HxdPartBlock>;
  public final cylinder:Array<HxdPartCylinder>;
  public final extrude:Array<HxdPartExtrude>;
  public final revolve:Array<HxdPartRevolve>;
  public final hole:Array<HxdPartHole>;
  public final fillet:Array<HxdPartFillet>;
  public final chamfer:Array<HxdPartChamfer>;
  public final boolean:Array<HxdPartBoolean>;
}

struct HxdPart {
  public final header:BlockHeader;
  public final length_unit:String;
  public final output:Null<String>;
  public final material:Null<String>;
  public final description:Null<String>;
  public final param:Array<HxdPartParam>;
  public final body:Array<HxdPartBody>;
  public final sketch:Array<HxdPartSketch>;
  public final profile:Array<HxdPartProfile>;
  public final block:Array<HxdPartBlock>;
  public final cylinder:Array<HxdPartCylinder>;
  public final extrude:Array<HxdPartExtrude>;
  public final revolve:Array<HxdPartRevolve>;
  public final hole:Array<HxdPartHole>;
  public final fillet:Array<HxdPartFillet>;
  public final chamfer:Array<HxdPartChamfer>;
  public final boolean:Array<HxdPartBoolean>;
}

/** Embedded `.part.hxd` schema loader and fixed 2-segment `<kind>.<slug>` block path mapping. */
class DocumentHxdSchema {
  static var cachedSchema:Null<Schema> = null;

  /** Raw embedded HXD schema source for CadKit parametric parts. */
  public static function source():String return Embed.text("../../../../schemas/parametric.schema.hxd");

  /** Parse and return the canonical `.part.hxd` schema. */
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

  /** Fixed 2-segment `<kind>.<slug>` path so `StructureTransaction` Rename and Move rewrite references losslessly. */
  public static function blockPath(block:Block):String return MateriaUnits.blockPath(block);

  /** Normalize a human-readable block label to a valid HXD identifier segment. */
  public static function slug(label:String):String return MateriaUnits.slug(label);
}
