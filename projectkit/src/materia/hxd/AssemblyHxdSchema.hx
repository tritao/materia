package materia.hxd;

import std.document.Block;
import std.schema.BlockHeader;
import std.schema.Quantity;
import std.schema.Schema;

struct HxdAssemblyParam {
  public final header:BlockHeader;
  public final value:Null<Quantity>;
  public final number:Null<Float>;
  public final description:Null<String>;
}

struct HxdAssemblyConnector {
  public final header:BlockHeader;
  public final name:Null<String>;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final rx:Quantity;
  public final ry:Quantity;
  public final rz:Quantity;
  public final quaternion:Null<Array<Float>>;
  public final reference:Null<String>;
}

struct HxdAssemblyComponent {
  public final header:BlockHeader;
  public final id:Null<String>;
  public final part_source:Null<String>;
  public final material:Null<String>;
  public final robot_flange_connector:Null<String>;
  public final connector:Array<HxdAssemblyConnector>;
}

struct HxdAssemblyOccurrence {
  public final header:BlockHeader;
  public final id:Null<String>;
  public final component:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final rx:Quantity;
  public final ry:Quantity;
  public final rz:Quantity;
  public final quaternion:Null<Array<Float>>;
  public final grounded:Null<Bool>;
  public final visible:Null<Bool>;
  public final group_path:Null<String>;
}

struct HxdAssemblyGroup {
  public final header:BlockHeader;
  public final path:Null<String>;
  public final occurrence:Array<HxdAssemblyOccurrence>;
}

struct HxdAssemblyMate {
  public final header:BlockHeader;
  public final id:Null<String>;
  public final kind:String;
  public final first:String;
  public final first_connector:String;
  public final second:String;
  public final second_connector:String;
  public final axis:Array<Float>;
  public final offset:Null<Quantity>;
  public final angle:Null<Quantity>;
}

struct HxdAssemblyJoint {
  public final header:BlockHeader;
  public final id:Null<String>;
  public final type:String;
  public final role:String;
  public final parent:String;
  public final parent_connector:String;
  public final child:String;
  public final child_connector:String;
  public final axis:Array<Float>;
  public final default_value:Null<Quantity>;
  public final lower:Null<Quantity>;
  public final upper:Null<Quantity>;
  public final velocity:Null<Quantity>;
  public final effort:Null<Quantity>;
  public final driven:Null<Bool>;
  public final passive:Null<Bool>;
  public final closure_tolerance:Null<Quantity>;
  public final bias_force:Null<Quantity>;
}

struct HxdAssemblyCoupling {
  public final header:BlockHeader;
  public final id:Null<String>;
  public final source:String;
  public final target:String;
  public final ratio:Float;
  public final offset:Float;
  public final efficiency:Null<Float>;
}

struct HxdAssemblyJointCoordinate {
  public final header:BlockHeader;
  public final joint:String;
  public final value:Quantity;
}

struct HxdAssemblyRootPose {
  public final header:BlockHeader;
  public final occurrence:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final rx:Quantity;
  public final ry:Quantity;
  public final rz:Quantity;
  public final quaternion:Null<Array<Float>>;
}

struct HxdAssemblyState {
  public final header:BlockHeader;
  public final joint_coordinate:Array<HxdAssemblyJointCoordinate>;
  public final root_pose:Array<HxdAssemblyRootPose>;
}

struct HxdAssembly {
  public final header:BlockHeader;
  public final version:Int;
  public final length_unit:String;
  public final description:Null<String>;
  public final author:Null<String>;
  public final param:Array<HxdAssemblyParam>;
  public final component:Array<HxdAssemblyComponent>;
  public final group:Array<HxdAssemblyGroup>;
  public final occurrence:Array<HxdAssemblyOccurrence>;
  public final mate:Array<HxdAssemblyMate>;
  public final joint:Array<HxdAssemblyJoint>;
  public final coupling:Array<HxdAssemblyCoupling>;
  public final state:Array<HxdAssemblyState>;
}

/** Embedded `.assembly.hxd` schema loader and fixed 2-segment `<kind>.<slug>` block path mapping. */
class AssemblyHxdSchema {
  static var cachedSchema:Null<Schema> = null;

  /** Raw embedded HXD schema source for Materia assemblies. */
  public static function source():String return Embed.text("../../../schemas/assembly.schema.hxd");

  /** Parse and return the canonical `.assembly.hxd` schema. */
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
