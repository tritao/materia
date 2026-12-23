package materia.casting;

/** One source contract for rectangular and round inserts. `body` is the
 * pre-cast steel envelope, including declared finishing stock. Hole frames and
 * usable depths describe the finished steel in the same authored coordinates.
 * InsertFinishing and InsertStages derive physical states; neither is stored as
 * a second source design. Replicated layers are separate from steel material.
 */
typedef InsertSpec = {
  var body:InsertBody;
  var holes:Array<InsertHole>;
  var origin:InsertOrigin;
  var anchorage:InsertAnchorage;
  var interfaces:Array<InterfaceRequirement>;
}

/** Source and tooling use the same body and holes; document codecs own versions. */
class InsertSpecCodec {
  public static function snapshot(raw:std.json.JsonValue):InsertSpec {
    var obj = CastingRecordCodec.requireObject(raw, "insert spec");
    CastingRecordCodec.jsonFields(obj, ["body", "holes", "origin", "interfaces", "anchorage"]);
    var bodyRaw = CastingRecordCodec.jsonField(obj, "body");
    var holesRaw = CastingRecordCodec.jsonField(obj, "holes");
    var interfacesRaw = CastingRecordCodec.jsonField(obj, "interfaces");
    var anchorageRaw = CastingRecordCodec.jsonField(obj, "anchorage");
    var body = InsertBodyCodec.snapshot(bodyRaw == null ? std.json.JsonValue.Null : bodyRaw);
    var holes = InsertHole.InsertHoleCodec.snapshot(holesRaw == null ? std.json.JsonValue.Null : holesRaw);
    var interfaces = InterfaceRequirement.InterfaceRequirements.snapshot(interfacesRaw == null
      ? std.json.JsonValue.Null : interfacesRaw);
    var origin = InsertOrigin.InsertOriginCodec.snapshot(CastingRecordCodec.jsonField(obj, "origin"), body, holes);
    var anchorage = InsertAnchorage.InsertAnchorageCodec.snapshot(anchorageRaw == null
      ? std.json.JsonValue.Null : anchorageRaw);
    InsertAnchorage.InsertAnchorageCodec.references(anchorage, body, holes, origin, interfaces);
    switch origin {
      case Fabricated(manufacturing):
        InsertManufacturing.InsertManufacturingCodec.references(manufacturing, holes, interfaces);
      case Catalogue(_):
    }
    return {body: body, holes: holes, origin: origin, anchorage: anchorage, interfaces: interfaces};
  }

  public static function record(spec:InsertSpec):std.json.JsonValue {
    if (spec == null) throw "Missing insert specification";
    return materia.project.CanonicalJson.toJsonValue({
      body: InsertBodyCodec.record(spec.body),
      anchorage: InsertAnchorage.InsertAnchorageCodec.record(spec.anchorage),
      holes: InsertHole.InsertHoleCodec.snapshot(materia.project.CanonicalJson.toJsonValue(spec.holes)),
      origin: InsertOrigin.InsertOriginCodec.record(spec.origin),
      interfaces: InterfaceRequirement.InterfaceRequirements.records(spec.interfaces)
    });
  }
}

/** Product retention geometry belongs to an insert, never to a casting cut primitive. */
typedef InsertCrimpedTail = {
  var length:Float;
  var width:Float;
  var thickness:Float;
  var wave:Float;
  var blend:Float;
}

enum InsertBody {
  Primitive(solid:CastingSolid);
  CrimpedSocket(mouth:CastingSolid, tail:InsertCrimpedTail);
}

class InsertBodyCodec {
  public static function copy(body:InsertBody):InsertBody return snapshot(record(body));

  public static function encode(body:InsertBody):String return materia.project.CanonicalJson.write(record(body));
  public static function decode(text:String):InsertBody return snapshot(CastingRecordCodec.parseJsonValue(text));
  public static function snapshot(raw:std.json.JsonValue):InsertBody {
    var obj = CastingRecordCodec.requireObject(raw, "insert body");
    var result = switch CastingRecordCodec.jsonString(obj, "kind") {
      case "primitive":
        CastingRecordCodec.jsonFields(obj, ["kind", "solid"]);
        var solid = CastingRecordCodec.jsonField(obj, "solid");
        Primitive(CastingSolid.CastingSolidCodec.snapshot(solid == null ? std.json.JsonValue.Null : solid));
      case "crimped-socket":
        CastingRecordCodec.jsonFields(obj, ["kind", "mouth", "tail"]);
        var mouth = CastingRecordCodec.jsonField(obj, "mouth");
        var tail = CastingRecordCodec.requireFieldObject(obj, "tail", "insert crimped tail");
        CastingRecordCodec.jsonFields(tail, ["length", "width", "thickness", "wave", "blend"]);
        CrimpedSocket(CastingSolid.CastingSolidCodec.snapshot(mouth == null ? std.json.JsonValue.Null : mouth),
          {
            length: CastingRecordCodec.jsonNumber(tail, "length"),
            width: CastingRecordCodec.jsonNumber(tail, "width"),
            thickness: CastingRecordCodec.jsonNumber(tail, "thickness"),
            wave: CastingRecordCodec.jsonNumber(tail, "wave"),
            blend: CastingRecordCodec.jsonNumber(tail, "blend")
          });
      default:
        throw "Unknown insert body kind";
    };
    validate(result);
    return result;
  }
  public static function record(body:InsertBody):std.json.JsonValue {
    validate(body);
    return switch body {
      case Primitive(solid):
        materia.project.CanonicalJson.toJsonValue({
          kind: "primitive",
          solid: CastingSolid.CastingSolidCodec.record(solid)
        });
      case CrimpedSocket(mouth, tail):
        materia.project.CanonicalJson.toJsonValue({
          kind: "crimped-socket",
          mouth: CastingSolid.CastingSolidCodec.record(mouth),
          tail: {length: tail.length, width: tail.width, thickness: tail.thickness, wave: tail.wave, blend: tail.blend}
        });
    };
  }
  public static function validate(body:InsertBody):Void {
    if (body == null) throw "Missing insert body";
    switch body {
      case Primitive(solid):
        CastingSolid.CastingSolidCodec.validate(solid);
      case CrimpedSocket(mouth, tail):
        CastingSolid.CastingSolidCodec.validate(mouth);
        var dimensions = switch mouth {
          case Cylinder(diameter, height):
            {diameter: diameter, height: height};
          default:
            throw "Crimped socket mouth must be cylindrical";
        };
        if (tail == null) throw "Missing insert crimped tail";
        for (value in [tail.length, tail.width, tail.thickness, tail.wave, tail.blend]) if (!Math.isFinite(value)
          || value <= 0) throw "Insert tail dimensions must be finite and positive";
        if (tail.width < dimensions.diameter || tail.thickness >= dimensions.diameter
          || tail.blend >= Math.min(dimensions.height,
          tail.length)) throw "Inconsistent insert crimped tail";
    }
  }
  public static function box(body:InsertBody, id:String):{width:Float, depth:Float, height:Float} {
    validate(body);
    return switch body {
      case Primitive(solid):
        CastingSolid.CastingSolidCodec.box(solid, id);
      case CrimpedSocket(_, _):
        throw "Unsupported non-box solid: " + id;
    };
  }
  public static function height(body:InsertBody):Float {
    validate(body);
    return switch body {
      case Primitive(solid):
        CastingSolid.CastingSolidCodec.height(solid);
      case CrimpedSocket(mouth, tail):
        CastingSolid.CastingSolidCodec.height(mouth) + tail.length;
    };
  }
  /** Exact planar end frames, positive end first. A crimped tail is not a
	 * second planar receiver. Frames describe the source body without changing
	 * its geometry or the authored hole coordinates. */
  public static function planarEndFrames(body:InsertBody):Array<materia.assembly.AssemblyRecord.AssemblyFrame> {
    var frames = [materia.assembly.AssemblyFrames.translation(0, 0, height(body))];
    switch body {
      case Primitive(_):
        frames.push(materia.assembly.AssemblyFrames.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
      case CrimpedSocket(_, _):
    }
    return frames;
  }

  /** Mouth span only; this is not a bounding-box approximation of the insert. */
  public static function mouth(body:InsertBody):CastingSolid return switch body {
    case Primitive(solid):
      solid;
    case CrimpedSocket(mouth, _):
      mouth;
  };
}

enum abstract InsertRole(String) to String {
  var TableMount = "table-mount";
  var LiftingMount = "lifting-mount";
  var ThreadedAnchor = "threaded-anchor";
  var GenericMount = "generic-mount";
  var GuideSeat = "guide-seat";
  var BearingSeat = "bearing-seat";
  var ColumnMount = "column-mount";
  var LevelingSeat = "leveling-seat";
  var HatchMount = "hatch-mount";
  var DriveMount = "drive-mount";
  var EnclosureMount = "enclosure-mount";
  var TrayClampMount = "tray-clamp-mount";
}

enum abstract InsertFinish(String) to String {
  var AsSupplied = "as-supplied";
  var GroundAfterCasting = "ground-after-casting";
  var MachinedAfterCasting = "machined-after-casting";
  var ReplicatedAfterCasting = "replicated-after-casting";
  var SourceAsCast = "as-cast";
}

class InsertFinishes {
  public static function values():Array<InsertFinish> return [
    InsertFinish.AsSupplied,
    InsertFinish.GroundAfterCasting,
    InsertFinish.MachinedAfterCasting,
    InsertFinish.ReplicatedAfterCasting,
    InsertFinish.SourceAsCast
  ];

  public static function read(token:String):InsertFinish {
    for (finish in values()) if ((finish:String) == token) return finish;
    throw "Invalid insert finish: " + token;
  }
  public static function tokens():Array<String> return [for (finish in values())(finish:String)];
}

/** Typed role vocabulary shared by source schemas and neutral validation. */
class InsertRoles {
  public static function values():Array<InsertRole> return [
    InsertRole.TableMount,
    InsertRole.LiftingMount,
    InsertRole.ThreadedAnchor,
    InsertRole.GenericMount,
    InsertRole.GuideSeat,
    InsertRole.BearingSeat,
    InsertRole.ColumnMount,
    InsertRole.LevelingSeat,
    InsertRole.HatchMount,
    InsertRole.DriveMount,
    InsertRole.EnclosureMount,
    InsertRole.TrayClampMount
  ];

  public static function read(token:String):InsertRole {
    for (role in values()) if ((role:String) == token) return role;
    throw "Invalid insert role: " + token;
  }
  public static function tokens():Array<String> return [for (role in values())(role:String)];
}
