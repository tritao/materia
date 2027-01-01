package materia.project.authoring;

import std.json.JsonValue;
import std.schema.BlockHeader;
import std.schema.Quantity;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity as QuantityMeta;

/** Typed schema contract for one `use` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyUseInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Canonical component ID resolved against the scoped ComponentRegistry.")
  public final component:Null<String>;
  @:rename("package")
  @:Doc("Optional alias for the component ID when referencing a package-qualified component.")
  public final pkg:Null<String>;
  @:Doc("Optional exact version pin.")
  public final version:Null<String>;
  @:Doc("Optional content digest pin.")
  public final sha256:Null<String>;
}

/** Typed schema contract for one `param` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyParamInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final value:Null<JsonValue>;
  public final export:Bool = false;
}

/** Typed schema contract for one `set` or `host` assignment block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyAssignInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final value:JsonValue;
}

/** Typed schema contract for one `variant` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyVariantInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("The alias declared by a `use` block.")
  public final of:String;
  public final set:Array<AssemblyAssignInput>;
}

/** Typed schema contract for one `component` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyComponentInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("The alias declared by a `use` block.")
  public final of:String;
  @:Doc("Optional #ID of a `variant` block supplying inherited parameter assignments.")
  public final variant:Null<String>;
  @:QuantityMeta("length")
  @:Default("0mm")
  public final x:Quantity;
  @:QuantityMeta("length")
  @:Default("0mm")
  public final y:Quantity;
  @:QuantityMeta("length")
  @:Default("0mm")
  public final z:Quantity;
  @:QuantityMeta("angle")
  @:Default("0deg")
  public final yaw:Quantity;
  @:QuantityMeta("angle")
  @:Default("0deg")
  public final pitch:Quantity;
  @:QuantityMeta("angle")
  @:Default("0deg")
  public final roll:Quantity;
  @:Doc("Explicitly fix this occurrence in world space; when omitted, explicit x/y/z/yaw/pitch/roll poses act as grounded seeds.")
  public final grounded:Null<Bool>;
  @:Doc("Mark a sub-assembly occurrence as flexible so its internal kinematic joints articulate independently per instance.")
  public final flexible:Bool = false;
  @:Doc("Optional per-instance joint coordinate overrides (map of joint/mate id -> mm or deg) for flexible sub-assemblies.")
  public final joint_overrides:Null<JsonValue>;
  public final set:Array<AssemblyAssignInput>;
  public final host:Array<AssemblyAssignInput>;
}

/** Typed schema contract for one declarative `pattern` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyPatternInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("linear,circular,mirror")
  public final kind:String = "linear";
  @:Doc("Source occurrence #id to replicate or reflect.")
  public final source:String;
  @:Doc("Instance count along primary axis (linear) or around circle (circular).")
  public final count:Int = 1;
  @:Doc("Step distance along primary axis (length quantity or mm) for linear patterns.")
  public final spacing:Null<JsonValue>;
  @:Doc("Primary axis ('x', 'y', 'z', '-x', '-y', '-z', or 3-vector [dx, dy, dz]).")
  public final axis:Null<JsonValue>;
  @:Doc("Instance count along secondary axis for 2D grid linear patterns.")
  public final count2:Int = 1;
  @:Doc("Step distance along secondary axis (length quantity or mm) for 2D grid linear patterns.")
  public final spacing2:Null<JsonValue>;
  @:Doc("Secondary axis ('x', 'y', 'z', or 3-vector) for 2D grid linear patterns.")
  public final axis2:Null<JsonValue>;
  @:Doc("Rotation center [x, y, z] (length quantities or mm) for circular patterns.")
  public final center:Null<JsonValue>;
  @:Doc("Angular step per instance (angle quantity or deg) for circular patterns.")
  public final angle_step:Null<JsonValue>;
  @:Doc("Total sweep angle (angle quantity or deg, default 360deg) for circular patterns.")
  public final total_angle:Null<JsonValue>;
  @:Doc("Whether circular pattern instances rotate with the sweep angle (default true).")
  public final rotate_instances:Bool = true;
  @:Doc("Mirror plane origin [x, y, z] (length quantities or mm).")
  public final plane_origin:Null<JsonValue>;
  @:Doc("Mirror plane normal [nx, ny, nz].")
  public final plane_normal:Null<JsonValue>;
  @:Doc("Optional list of 0-based instance indices to omit from expansion.")
  public final skip:Null<JsonValue>;
}

/** Typed schema contract for one `mate` block inside `.assembly.hxon`. */
struct AssemblyMateInput {
  public final header:BlockHeader;
  @:Doc("Source occurrence port in '<occurrenceId>.<portName>' form.")
  public final from:String;
  @:Doc("Target occurrence port in '<occurrenceId>.<portName>' form.")
  public final to:String;
  public final kind:String = "fixed";
  @:Doc("Optional mate frame alignment: 'coincident' (default, identity frame match) or 'face_to_face' (180deg flip around local X so outward +Z normals oppose).")
  public final align:Null<String>;
  @:Doc("Optional rotation around the mated port Z axis (angle quantity e.g. 90deg / 1.5708rad, or bare number in deg; default 0deg).")
  public final roll:Null<JsonValue>;
  @:Doc("Optional translation offset in parent port local frame: scalar length (along +Z) or 3-vector [dx, dy, dz] in mm (default [0, 0, 0]).")
  public final offset:Null<JsonValue>;
  @:Doc("Optional X translation offset in parent port local frame (length quantity or mm; default 0mm).")
  public final offsetX:Null<JsonValue>;
  @:Doc("Optional Y translation offset in parent port local frame (length quantity or mm; default 0mm).")
  public final offsetY:Null<JsonValue>;
  @:Doc("Optional Z translation offset in parent port local frame (length quantity or mm; default 0mm).")
  public final offsetZ:Null<JsonValue>;
  @:Doc("Optional kinematic joint axis ('x', 'y', 'z', '-x', '-y', '-z', or 3-vector; default 'z').")
  public final axis:Null<JsonValue>;
  @:Doc("Optional lower joint limit (mm for prismatic, deg for revolute).")
  public final min:Null<JsonValue>;
  @:Doc("Optional upper joint limit (mm for prismatic, deg for revolute).")
  public final max:Null<JsonValue>;
  @:Doc("Optional current joint coordinate (mm for prismatic, deg for revolute/continuous; default 0).")
  public final value:Null<JsonValue>;
  @:Doc("Optional home joint coordinate (mm for prismatic, deg for revolute/continuous; default 0).")
  public final home:Null<JsonValue>;
  @:Doc("Optional target distance for 'distance' or 'planar' mates (length quantity e.g. 25mm, or bare number in mm).")
  public final distance:Null<JsonValue>;
  @:Doc("Optional target angle for 'angle' mates (angle quantity e.g. 45deg / 0.785rad, or bare number in deg).")
  public final angle:Null<JsonValue>;
}

/** Typed schema contract for one `term` block inside a `couple` block. */
struct AssemblyCoupleTermInput {
  public final header:BlockHeader;
  @:Doc("Driver kinematic mate ID.")
  public final joint:String;
  @:Doc("Linear weight for this driver joint.")
  public final ratio:Float = 1.0;
}

/** Typed schema contract for one `couple` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyCoupleInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Target kinematic mate ID (e.g. '#j_z_right' or 'j_z_right').")
  public final driven:String;
  @:Doc("Single driver kinematic mate ID (shorthand for one 'term' child).")
  public final driver:Null<String>;
  @:Doc("Linear multiplier applied to 'driver' (e.g. -2.0 for 2:1 gear inversion, or 5.0/360.0 for leadscrew).")
  public final ratio:Float = 1.0;
  @:Doc("Optional constant offset in driven joint units (mm for prismatic, deg for revolute; default 0).")
  public final offset:Null<JsonValue>;
  public final term:Array<AssemblyCoupleTermInput>;
}

/** Typed schema contract for one `connection` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyConnectionInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Service domain kind (e.g. 'fluid.gas', 'electrical.power', 'pneumatic.air', 'signal.io', 'welding.wire').")
  public final kind:String;
  @:Doc("Source occurrence port in '<occurrenceId>.<portName>' form.")
  public final from:String;
  @:Doc("Target occurrence port in '<occurrenceId>.<portName>' form.")
  public final to:String;
  @:Doc("Optional cable, hose, or line specification (e.g. '6mm PU hose').")
  public final spec:Null<String>;
  @:QuantityMeta("length")
  @:Doc("Optional nominal routed line length.")
  public final length:Null<Quantity>;
}

/** Typed schema contract for one `bomItem` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyBomItemInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Supplier or internal part number for parts-list aggregation.")
  public final partNumber:String;
  public final quantity:Float = 1.0;
  public final unit:String = "ea";
  public final category:String = "consumable";
  public final manufacturer:Null<String>;
  @:Doc("Optional occurrence ID this non-geometric item belongs to.")
  public final forOccurrence:Null<String>;
}

/** Typed schema contract for one promoted `port` block inside `.assembly.hxon`. */
@:Labels(1)
struct AssemblyPortInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Child occurrence port in '<occurrenceId>.<portName>' form.")
  public final target:String;
}

/** Root typed schema contract for fixed-grammar ADR-006 `.assembly.hxon` files (`assembly.schema.hxon`). */
@:Block("assembly")
@:Labels(1)
struct AssemblySchemaInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("mm,cm,m,in,ft")
  public final length_unit:String = "mm";
  public final use:Array<AssemblyUseInput>;
  public final param:Array<AssemblyParamInput>;
  public final variant:Array<AssemblyVariantInput>;
  public final component:Array<AssemblyComponentInput>;
  public final mate:Array<AssemblyMateInput>;
  public final couple:Array<AssemblyCoupleInput>;
  public final connection:Array<AssemblyConnectionInput>;
  public final bomItem:Array<AssemblyBomItemInput>;
  public final port:Array<AssemblyPortInput>;
  public final pattern:Array<AssemblyPatternInput>;
}
