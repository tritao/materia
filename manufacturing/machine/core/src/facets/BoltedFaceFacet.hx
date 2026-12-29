package materia.machine.facets;

import materia.component.Blueprint;
import std.expression.Value;
import std.units.Angle;
import std.units.Length;

/** A bolt or pin hole axis in a local face frame (`x`, `y`). */
struct BoltHole2D {
  public final x:Length;
  public final y:Length;

  public function toValue():Value {
    return Record([
      "x" => FacetCodec.lengthValue(x),
      "y" => FacetCodec.lengthValue(y)
    ]);
  }

  public static function fromValue(value:Value):Result<BoltHole2D, String> {
    return switch value {
      case Record(fields):
        Ok(BoltHole2D(try FacetCodec.requireLength(fields, "x"), try FacetCodec.requireLength(fields, "y")));
      default:
        Err("Expected BoltHole2D record");
    };
  }
}

/** Counterbore recess for a clamped fastener head. */
struct BoltRecessSpec {
  public final diameter:Length;
  public final depth:Length;

  public function toValue():Value {
    return Record([
      "diameter" => FacetCodec.lengthValue(diameter),
      "depth" => FacetCodec.lengthValue(depth)
    ]);
  }

  public static function fromValue(fields:Map<String, Value>):Result<BoltRecessSpec, String> {
    return Ok(BoltRecessSpec(try FacetCodec.requireLength(fields, "diameter"),
      try FacetCodec.requireLength(fields, "depth")));
  }
}

/** Drawn adjustment slot centred on each hole along `"x"` or `"y"`. */
struct BoltSlotSpec {
  public final width:Length;
  public final halfTravel:Length;
  public final axis:String;

  public function toValue():Value {
    return Record([
      "width" => FacetCodec.lengthValue(width),
      "halfTravel" => FacetCodec.lengthValue(halfTravel),
      "axis" => Text(axis)
    ]);
  }

  public static function fromValue(fields:Map<String, Value>):Result<BoltSlotSpec, String> {
    final axis = try FacetCodec.requireText(fields, "axis");
    if (axis != "x" && axis != "y") return Err('Invalid BoltSlotSpec axis "$axis"');
    return Ok(BoltSlotSpec(try FacetCodec.requireLength(fields, "width"),
      try FacetCodec.requireLength(fields, "halfTravel"), axis));
  }
}

/** Material a receiving thread is cut in; sets minimum engagement in nominal diameters. */
enum ThreadMaterialKind {
  Steel;
  CastIron;
  Aluminium;
}

/** Fastening role of a bolted face (matches `materia.machine.component.BoltedRole`). */
enum BoltedFaceRole {
  Clamped(size:Null<String>, clearance:Length, grip:Length, recess:Null<BoltRecessSpec>);
  Receiving(size:Null<String>, depth:Length, thickness:Length, through:Bool, material:ThreadMaterialKind);
  Through(size:Null<String>, clearance:Length, thickness:Length);
}

/** Options for `BoltedFaceFacet.clamped` and `BoltedFaceFacet.clampedToSuit`. */
typedef BoltedFaceClampedOptions = {
  ?size:String,
  ?recess:BoltRecessSpec,
  ?drawn:Bool,
  ?washer:Bool,
  ?alternative:String,
  ?portName:String
}

/** Options for `BoltedFaceFacet.tapped`. */
typedef BoltedFaceTappedOptions = {
  ?through:Bool,
  ?material:ThreadMaterialKind,
  ?rated:Bool,
  ?portName:String
}

/** Options for `BoltedFaceFacet.drilledToSuit`. */
typedef BoltedFaceDrilledOptions = {
  ?material:ThreadMaterialKind,
  ?size:String,
  ?through:Bool,
  ?portName:String
}

/** Options for `BoltedFaceFacet.through`. */
typedef BoltedFaceThroughOptions = {
  ?size:String,
  ?drawn:Bool,
  ?portName:String
}

/**
 * Pure-data bolted mounting face facet (`machinekit.bolted-face`).
 *
 * Mirrors `materia.machine.component.BoltedFace` with zero CadKit or native dependency so
 * Blueprint producers (and Wasm / `BlueprintIntegrity` consumers) can inspect
 * hole patterns, roles, clearances, thread depths, and footprints deterministically.
 */
struct BoltedFaceFacet {
  public static inline final KIND = "machinekit.bolted-face";

  public final id:String;
  public final pose:BlueprintPose;
  public final role:BoltedFaceRole;
  public final holes:Null<Array<BoltHole2D>>;
  public final width:Length;
  public final height:Length;
  public final drawn:Bool = true;
  public final washer:Bool = false;
  public final alternative:Null<String> = null;
  public final rated:Bool = false;
  public final lowHead:Bool = false;
  public final slot:Null<BoltSlotSpec> = null;
  public final portName:Null<String> = null;

  /** Minimum thread engagement factor in nominal diameters, matching `BoltedFace.engagementFactor`. */
  public static function engagementFactor(material:ThreadMaterialKind):Float {
    return switch material {
      case Steel: 1.0;
      case CastIron: 1.5;
      case Aluminium: 2.0;
    };
  }

  /** Evenly spaced bolt-circle holes on pitch circle diameter `pcd`, starting at `startAngle`. */
  public static function boltCircleHoles(pcd:Length, count:Int, ?startAngle:Angle):Array<BoltHole2D> {
    if (count <= 0) return [];
    final radius = pcd / 2.0;
    final start = startAngle ?? Angle.deg(45.0);
    final step = Angle.rev(1.0) / count;
    return [for (i in 0...count) {
      final theta = start + step * i;
      BoltHole2D(radius * theta.cos(), radius * theta.sin());
    }];
  }

  /** Rectangular four-corner hole pattern centred on the face origin. */
  public static function rectangularHoles(spacingX:Length, spacingY:Length):Array<BoltHole2D> {
    final hx = spacingX / 2.0;
    final hy = spacingY / 2.0;
    return [
      BoltHole2D(-hx, -hy),
      BoltHole2D(hx, -hy),
      BoltHole2D(hx, hy),
      BoltHole2D(-hx, hy)
    ];
  }

  public static function clamped(id:String, pose:BlueprintPose, holes:Array<BoltHole2D>, clearance:Length, grip:Length,
      ?options:BoltedFaceClampedOptions):BoltedFaceFacet {
    return BoltedFaceFacet(id, pose, Clamped(options?.size, clearance, grip, options?.recess), holes, Length.zero(),
      Length.zero(), options?.drawn ?? true, options?.washer ?? false, options?.alternative, false, false, null,
      options?.portName);
  }

  public static function clampedToSuit(id:String, pose:BlueprintPose, width:Length, height:Length, clearance:Length,
      grip:Length, ?options:BoltedFaceClampedOptions):BoltedFaceFacet {
    return BoltedFaceFacet(id, pose, Clamped(options?.size, clearance, grip, options?.recess), null, width, height,
      false, options?.washer ?? false, null, false, false, null, options?.portName);
  }

  public static function tapped(id:String, pose:BlueprintPose, holes:Array<BoltHole2D>, size:String, depth:Length,
      thickness:Length, ?options:BoltedFaceTappedOptions):BoltedFaceFacet {
    return BoltedFaceFacet(id, pose,
      Receiving(size, depth, thickness, options?.through ?? false, options?.material ?? Steel), holes, Length.zero(),
      Length.zero(), true, false, null, options?.rated ?? false, false, null, options?.portName);
  }

  public static function drilledToSuit(id:String, pose:BlueprintPose, width:Length, height:Length, depth:Length,
      thickness:Length, ?options:BoltedFaceDrilledOptions):BoltedFaceFacet {
    return BoltedFaceFacet(id, pose,
      Receiving(options?.size, depth, thickness, options?.through ?? false, options?.material ?? Steel), null, width,
      height, true, false, null, false, false, null, options?.portName);
  }

  public static function through(id:String, pose:BlueprintPose, holes:Array<BoltHole2D>, clearance:Length,
      thickness:Length, ?options:BoltedFaceThroughOptions):BoltedFaceFacet {
    return BoltedFaceFacet(id, pose, Through(options?.size, clearance, thickness), holes, Length.zero(), Length.zero(),
      options?.drawn ?? true, false, null, false, false, null, options?.portName);
  }

  public function isClamped():Bool {
    return switch role {
      case Clamped(_, _, _, _): true;
      default: false;
    };
  }

  public function validate():Result<Void, String> {
    if (id.trim() == "") return Err("BoltedFaceFacet needs a non-empty id");
    if (!pose.isValid()) return Err('BoltedFaceFacet "$id" has an invalid pose');
    if (holes != null) {
      if (holes.length == 0) return Err('BoltedFaceFacet "$id" lists no holes');
      for (h in holes) {
        if (!h.x.isFinite() || !h.y.isFinite()) return Err('BoltedFaceFacet "$id" has a non-finite hole');
      }
    }
    switch role {
      case Clamped(_, clearance, grip, recess):
        if (holes == null && (width <= Length.zero() || height <= Length.zero()))
          return Err('Clamped face "$id" needs holes or a positive footprint');
        if (!clearance.isFinite() || clearance <= Length.zero() || !grip.isFinite() || grip <= Length.zero())
          return Err('Clamped face "$id" needs positive clearance and grip');
        if (recess != null
          && (!recess.diameter.isFinite() || recess.diameter <= clearance || !recess.depth.isFinite()
          || recess.depth <= Length.zero())) {
          return Err('Clamped face "$id" has an invalid recess');
        }
      case Through(_, clearance, thickness):
        if (holes == null) return Err('Through face "$id" needs explicit holes');
        if (!clearance.isFinite() || clearance <= Length.zero() || !thickness.isFinite() || thickness <= Length.zero())
          return Err('Through face "$id" needs positive clearance and thickness');
      case Receiving(size, depth, thickness, _, _):
        if (!depth.isFinite() || depth <= Length.zero() || !thickness.isFinite() || thickness < depth)
          return Err('Receiving face "$id" needs positive thread depth within its thickness');
        if (holes == null && (width <= Length.zero() || height <= Length.zero()))
          return Err('Receiving face "$id" drilled to suit needs a positive footprint');
        if (holes != null && (size == null || size.trim() == ""))
          return Err('Receiving face "$id" with tapped holes needs a thread size');
    }
    if (slot != null) {
      if (!drawn || !slot.width.isFinite() || slot.width <= Length.zero() || !slot.halfTravel.isFinite()
        || slot.halfTravel <= Length.zero() || (slot.axis != "x" && slot.axis != "y")) {
        return Err('BoltedFaceFacet "$id" has invalid slots');
      }
    }
    return Ok();
  }

  public function toFacet():BlueprintFacet {
    final fields:Map<String, Value> = [
      "id" => Text(id),
      "pose" => FacetCodec.encodePose(pose),
      "width" => FacetCodec.lengthValue(width),
      "height" => FacetCodec.lengthValue(height),
      "drawn" => Boolean(drawn),
      "washer" => Boolean(washer),
      "rated" => Boolean(rated),
      "lowHead" => Boolean(lowHead)
    ];
    if (holes != null) fields.set("holes", List([for (h in holes) h.toValue()]));
    if (alternative != null && alternative.trim() != "") fields.set("alternative", Text(alternative));
    if (slot != null) fields.set("slot", slot.toValue());
    if (portName != null && portName.trim() != "") fields.set("portName", Text(portName));

    switch role {
      case Clamped(size, clearance, grip, recess):
        fields.set("role", Text("clamped"));
        if (size != null && size.trim() != "") fields.set("size", Text(size));
        fields.set("clearance", FacetCodec.lengthValue(clearance));
        fields.set("grip", FacetCodec.lengthValue(grip));
        if (recess != null) fields.set("recess", recess.toValue());
      case Receiving(size, depth, thickness, through, material):
        fields.set("role", Text("receiving"));
        if (size != null && size.trim() != "") fields.set("size", Text(size));
        fields.set("depth", FacetCodec.lengthValue(depth));
        fields.set("thickness", FacetCodec.lengthValue(thickness));
        fields.set("through", Boolean(through));
        fields.set("material", Text(materialToString(material)));
      case Through(size, clearance, thickness):
        fields.set("role", Text("through"));
        if (size != null && size.trim() != "") fields.set("size", Text(size));
        fields.set("clearance", FacetCodec.lengthValue(clearance));
        fields.set("thickness", FacetCodec.lengthValue(thickness));
    }
    return BlueprintFacet(KIND, fields);
  }

  public static function fromFacet(facet:BlueprintFacet):Result<BoltedFaceFacet, String> {
    _ = try FacetCodec.requireKind(facet, KIND);
    final f = facet.fields;
    final id = try FacetCodec.requireText(f, "id");
    final pose = try FacetCodec.decodePose(f, "pose");
    final roleKind = try FacetCodec.requireText(f, "role");
    final size = try FacetCodec.optionalText(f, "size");
    final role:BoltedFaceRole = switch roleKind {
      case "clamped":
        final clearance = try FacetCodec.requireLength(f, "clearance");
        final grip = try FacetCodec.requireLength(f, "grip");
        final recessMap = try FacetCodec.optionalRecord(f, "recess");
        final recess = recessMap == null ? null : try BoltRecessSpec.fromValue(recessMap);
        Clamped(size, clearance, grip, recess);
      case "receiving":
        final depth = try FacetCodec.requireLength(f, "depth");
        final thickness = try FacetCodec.requireLength(f, "thickness");
        final through = try FacetCodec.optionalBool(f, "through", false);
        final matName = try FacetCodec.requireText(f, "material");
        final material = try materialFromString(matName);
        Receiving(size, depth, thickness, through, material);
      case "through":
        final clearance = try FacetCodec.requireLength(f, "clearance");
        final thickness = try FacetCodec.requireLength(f, "thickness");
        Through(size, clearance, thickness);
      default:
        return Err('Unknown BoltedFaceRole "$roleKind"');
    };

    final rawHoles = try FacetCodec.optionalList(f, "holes");
    var holes:Null<Array<BoltHole2D>> = null;
    if (rawHoles != null) {
      final decodedHoles:Array<BoltHole2D> = [];
      for (item in rawHoles) decodedHoles.push(try BoltHole2D.fromValue(item));
      holes = decodedHoles;
    }

    final width = (try FacetCodec.optionalLength(f, "width")) ?? Length.zero();
    final height = (try FacetCodec.optionalLength(f, "height")) ?? Length.zero();
    final drawn = try FacetCodec.optionalBool(f, "drawn", true);
    final washer = try FacetCodec.optionalBool(f, "washer", false);
    final alternative = try FacetCodec.optionalText(f, "alternative");
    final rated = try FacetCodec.optionalBool(f, "rated", false);
    final lowHead = try FacetCodec.optionalBool(f, "lowHead", false);
    final slotMap = try FacetCodec.optionalRecord(f, "slot");
    final slot = slotMap == null ? null : try BoltSlotSpec.fromValue(slotMap);
    final portName = try FacetCodec.optionalText(f, "portName");

    final result = BoltedFaceFacet(id, pose, role, holes, width, height, drawn, washer, alternative, rated,
      lowHead, slot, portName);
    _ = try result.validate();
    return Ok(result);
  }

  public static function allFrom(blueprint:Blueprint):Result<Array<BoltedFaceFacet>, String> {
    final out:Array<BoltedFaceFacet> = [];
    for (facet in blueprint.facetsOf(KIND)) out.push(try fromFacet(facet));
    return Ok(out);
  }

  static function materialToString(material:ThreadMaterialKind):String {
    return switch material {
      case Steel: "steel";
      case CastIron: "cast-iron";
      case Aluminium: "aluminium";
    };
  }

  static function materialFromString(name:String):Result<ThreadMaterialKind, String> {
    return switch name {
      case "steel": Ok(Steel);
      case "cast-iron": Ok(CastIron);
      case "aluminium", "aluminum": Ok(Aluminium);
      default: Err('Unknown ThreadMaterialKind "$name"');
    };
  }
}
