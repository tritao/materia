package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertMaterial.InsertMaterialSpec;

enum abstract InsertMakeProcess(String) to String {
  var MachinedSteel = "machined-steel-insert";
}

/** A stock selection is a source design choice, not evidence of delivered stock. */
enum InsertBlank {
  Unselected;
  Stock(reference:String, solid:CastingSolid, partToStock:AssemblyFrame);
}

enum abstract InsertHoleRoute(String) to String {
  var BeforeCasting = "before-casting";
  var TransferAfterCasting = "transfer-after-casting";
}

/** Limits are authored numbers when the inspection is declared. An absent
 * inspection remains a missing requirement; it never becomes a zero tolerance.
 */
enum InsertInspection {
  MaterialIdentity;
  BlankDimensions(toleranceMm:Float);
  HolePosition(holeId:String, toleranceMm:Float);
  ThreadGauge(holeId:String);
  FaceFlatness(interfaceId:String, toleranceMm:Float);
  BondSurface;
}

/** Fabricated-insert manufacturing choices. Operations are derived from these
 * choices and the owning insert's body/holes/interfaces, without storing a second
 * copy of its geometry. The enclosing source document fingerprints all of them.
 */
typedef InsertManufacturing = {
  var material:InsertMaterialSpec;
  var blank:InsertBlank;
  /** Only declared routes are listed; an unlisted source hole has no decided route. */
  var holeRoutes:Array<{holeId:String, route:InsertHoleRoute}>;
  var mountingRequirements:Array<InsertMountHoleRequirement>;
  var inspections:Array<InsertInspection>;
  var processReference:CastingInput.CastingTextInput;
}

class InsertManufacturingCodec {
  /** A complete typed draft with no invented stock, hole route or inspection limit. */
  public static function draft(material:InsertMaterialSpec):InsertManufacturing return {
    material: InsertMaterial.InsertMaterials.snapshot(materia.project.CanonicalJson.toJsonValue(material)),
    blank: Unselected,
    holeRoutes: [],
    mountingRequirements: [],
    inspections: [],
    processReference: CastingInput.CastingTextInput.Unresolved("shop process, including workholding and surface preparation")
  };

  public static function snapshot(raw:std.json.JsonValue):InsertManufacturing {
    final obj = CastingRecordCodec.requireObject(raw, "insert manufacturing");
    CastingRecordCodec.jsonFields(obj,
      ["material", "blank", "holeRoutes", "mountingRequirements", "inspections", "processReference"]);
    final blankRaw = CastingRecordCodec.requireFieldObject(obj, "blank", "insert blank");
    final blank:InsertBlank = switch CastingRecordCodec.jsonString(blankRaw, "kind") {
      case "unselected":
        CastingRecordCodec.jsonFields(blankRaw, ["kind"]);
        Unselected;
      case "stock":
        CastingRecordCodec.jsonFields(blankRaw, ["kind", "reference", "solid", "partToStock"]);
        final solidRaw = CastingRecordCodec.jsonField(blankRaw, "solid");
        Stock(text(blankRaw, "reference"),
          CastingSolid.CastingSolidCodec.snapshot(solidRaw ?? std.json.JsonValue.Null),
          CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(blankRaw, "partToStock")));
      default:
        throw "Unknown insert blank kind";
    };
    final routes:Array<{holeId:String, route:InsertHoleRoute}> = [];
    final seen:Map<String, Bool> = [];
    for (rowValue in limited(obj, "holeRoutes")) {
      final row = CastingRecordCodec.requireObject(rowValue, "insert manufacturing hole route");
      CastingRecordCodec.jsonFields(row, ["holeId", "route"]);
      final id = CastingRecordCodec.jsonString(row, "holeId");
      CastingFeatureCodec.identifier(id);
      if (seen.exists(id)) throw "Duplicate insert manufacturing hole route: " + id;
      seen.set(id, true);
      final route:InsertHoleRoute = switch CastingRecordCodec.jsonString(row, "route") {
        case "before-casting":
          InsertHoleRoute.BeforeCasting;
        case "transfer-after-casting":
          TransferAfterCasting;
        default:
          throw "Unknown insert manufacturing hole route";
      };
      routes.push({holeId: id, route: route});
    }
    routes.sort((a, b) -> std.Comparison.compare(a.holeId, b.holeId));
    final inspections:Array<InsertInspection> = [];
    final keys:Map<String, Bool> = [];
    for (rowValue in limited(obj, "inspections")) {
      final row = CastingRecordCodec.requireObject(rowValue, "insert inspection");
      final kind = CastingRecordCodec.jsonString(row, "kind");
      final inspection:InsertInspection = switch kind {
        case "material-identity":
          CastingRecordCodec.jsonFields(row, ["kind"]);
          MaterialIdentity;
        case "bond-surface":
          CastingRecordCodec.jsonFields(row, ["kind"]);
          BondSurface;
        case "blank-dimensions":
          CastingRecordCodec.jsonFields(row, ["kind", "toleranceMm"]);
          BlankDimensions(tolerance(row));
        case "hole-position":
          CastingRecordCodec.jsonFields(row, ["kind", "holeId", "toleranceMm"]);
          HolePosition(identifier(row, "holeId"), tolerance(row));
        case "thread-gauge":
          CastingRecordCodec.jsonFields(row, ["kind", "holeId"]);
          ThreadGauge(identifier(row, "holeId"));
        case "face-flatness":
          CastingRecordCodec.jsonFields(row, ["kind", "interfaceId", "toleranceMm"]);
          FaceFlatness(identifier(row, "interfaceId"), tolerance(row));
        default:
          throw "Unknown insert inspection kind";
      };
      final key = inspectionKey(inspection);
      if (keys.exists(key)) throw "Duplicate insert manufacturing inspection: " + key;
      keys.set(key, true);
      inspections.push(inspection);
    }
    inspections.sort((a, b) -> std.Comparison.compare(inspectionKey(a), inspectionKey(b)));
    final refRaw = CastingRecordCodec.jsonField(obj, "processReference");
    final reference = CastingInput.CastingInputs.text(refRaw ?? std.json.JsonValue.Null);
    if (reference is Known(value)) {
      validText(value);
    }
    final materialRaw = CastingRecordCodec.jsonField(obj, "material");
    final reqRaw = CastingRecordCodec.jsonField(obj, "mountingRequirements");
    return {
      material: InsertMaterial.InsertMaterials.snapshot(materialRaw ?? std.json.JsonValue.Null),
      blank: blank,
      holeRoutes: routes,
      mountingRequirements: InsertMountHoleRequirement.InsertMountHoleRequirements
        .snapshot(reqRaw ?? std.json.JsonValue.Null),
      inspections: inspections,
      processReference: reference
    };
  }

  public static function record(plan:InsertManufacturing):std.json.JsonValue {
    if (plan == null) throw "Missing insert manufacturing record";
    if (plan.inspections == null
      || plan.holeRoutes == null || plan.mountingRequirements == null) {
      throw "Invalid insert manufacturing lists";
    }
    final copy = snapshot(materia.project.CanonicalJson.toJsonValue({
      material: plan.material,
      blank: blankRecord(plan.blank),
      holeRoutes: plan.holeRoutes,
      mountingRequirements: InsertMountHoleRequirement.InsertMountHoleRequirements.records(plan.mountingRequirements),
      inspections: [for (inspection in plan.inspections) inspectionRecord(inspection)],
      processReference: CastingInput.CastingInputs.textRecord(plan.processReference)
    }));
    return materia.project.CanonicalJson.toJsonValue({
      material: copy.material,
      blank: blankRecord(copy.blank),
      holeRoutes: copy.holeRoutes,
      mountingRequirements: InsertMountHoleRequirement.InsertMountHoleRequirements.records(copy.mountingRequirements),
      inspections: [for (inspection in copy.inspections) inspectionRecord(inspection)],
      processReference: CastingInput.CastingInputs.textRecord(copy.processReference)
    });
  }

  public static function references(plan:InsertManufacturing,
      holes:Array<InsertHole>,
      interfaces:Array<InterfaceRequirement>):Void {
    final holeIds = [for (hole in holes) hole.id];
    final interfaceIds = [for (requirement in interfaces) requirement.id];
    InsertMountHoleRequirement.InsertMountHoleRequirements.references(plan.mountingRequirements, holes);
    for (requirement in plan.mountingRequirements) {
      final expected:Null<InsertHoleRoute> = switch HoleClearanceBudget.HoleClearanceBudgets.choose(requirement.budget,
        requirement.permittedRoutes) {
          case UsePreCast(_):
            InsertHoleRoute.BeforeCasting;
          case UseTransfer(_), ProposeTransfer(_):
            InsertHoleRoute.TransferAfterCasting;
          case AwaitInputs(_), ChangeDesign(_):
            null;
        };
      final choices = plan.holeRoutes.filter(choice -> choice.holeId == requirement.holeId);
      if (expected == null ? choices.length != 0 : choices.length != 1 || choices[0].route
        != expected) {
        throw "Manufacturing hole route differs from clearance budget: " + requirement.holeId;
      }
    }
    for (choice in plan.holeRoutes) {
      if (!holeIds.contains(choice.holeId)) throw "Manufacturing route names unknown insert hole: " + choice.holeId;
    }
    for (inspection in plan.inspections) {
      switch inspection {
        case HolePosition(id, _):
          if (!holeIds.contains(id)) throw "Inspection names unknown insert hole: " + id;
        case ThreadGauge(id):
          if (holes.count(hole -> hole.id == id
            && hole.thread != null) != 1) {
            throw "Thread inspection requires a source threaded hole: " + id;
          }
        case FaceFlatness(id, _):
          if (!interfaceIds.contains(id)) throw "Inspection names unknown source interface: " + id;
          final requirement = interfaces.filter(requirement -> requirement.id == id)[0];
          if (requirement.geometry is Line(_)) {
            throw "Flatness inspection requires a plane: " + id;
          }
        case MaterialIdentity, BlankDimensions(_), BondSurface:
      }
    }
  }

  public static function blankRecord(blank:InsertBlank):std.json.JsonValue {
    if (blank == null) throw "Missing insert blank selection";
    return switch blank {
      case Unselected:
        materia.project.CanonicalJson.toJsonValue({kind: "unselected"});
      case Stock(reference, solid, frame):
        validText(reference);
        materia.assembly.AssemblyCodec.validateFrame(frame);
        materia.project.CanonicalJson.toJsonValue({
          kind: "stock",
          reference: reference,
          solid: CastingSolid.CastingSolidCodec.record(solid),
          partToStock: materia.assembly.AssemblyFrames.record(frame)
        });
    };
  }
  public static function inspectionRecord(inspection:InsertInspection):std.json.JsonValue return switch inspection {
    case MaterialIdentity:
      materia.project.CanonicalJson.toJsonValue({kind: "material-identity"});
    case BondSurface:
      materia.project.CanonicalJson.toJsonValue({kind: "bond-surface"});
    case BlankDimensions(t):
      materia.project.CanonicalJson.toJsonValue({kind: "blank-dimensions", toleranceMm: t});
    case HolePosition(id, t):
      materia.project.CanonicalJson.toJsonValue({kind: "hole-position", holeId: id, toleranceMm: t});
    case ThreadGauge(id):
      materia.project.CanonicalJson.toJsonValue({kind: "thread-gauge", holeId: id});
    case FaceFlatness(id, t):
      materia.project.CanonicalJson.toJsonValue({kind: "face-flatness", interfaceId: id, toleranceMm: t});
  };
  public static function inspectionKey(inspection:InsertInspection):String return switch inspection {
    case MaterialIdentity:
      "material-identity";
    case BondSurface:
      "bond-surface";
    case BlankDimensions(_):
      "blank-dimensions";
    case HolePosition(id, _):
      "hole-position/" + id;
    case ThreadGauge(id):
      "thread-gauge/" + id;
    case FaceFlatness(id, _):
      "face-flatness/" + id;
  };
  static function identifier(obj:std.json.JsonObject, field:String):String {
    final id = CastingRecordCodec.jsonString(obj, field);
    CastingFeatureCodec.identifier(id);
    return id;
  }
  static function tolerance(obj:std.json.JsonObject):Float {
    final value = CastingRecordCodec.jsonNumber(obj, "toleranceMm");
    if (value <= 0) throw "Insert inspection tolerance must be positive";
    return value;
  }
  static function limited(obj:std.json.JsonObject, field:String):Array<std.json.JsonValue> {
    final rows = CastingRecordCodec.jsonArray(obj, field);
    if (rows.length > 512) throw "Too many insert manufacturing records: " + field;
    return rows;
  }
  static function validText(value:String):Void {
    if (value == null || value.trim() == ""
      || materia.assembly.AssemblyCodec.containsNul(value)) {
      throw "Invalid insert manufacturing text";
    }
  }
  static function text(obj:std.json.JsonObject, field:String):String {
    final value = CastingRecordCodec.jsonString(obj, field);
    validText(value);
    return value;
  }
}
