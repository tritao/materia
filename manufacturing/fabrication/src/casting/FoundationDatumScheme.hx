package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InterfaceRequirement.InterfaceRequirements;

enum DatumReference {
  BodyFace(faceId:String);
  FeatureFace(featureId:String, faceId:String);
  InsertInterface(insertId:String, interfaceId:String);
  InsertHole(insertId:String, holeId:String);
}

typedef FoundationDatum = {
  var id:String;
  var reference:DatumReference;
  /** In foundation coordinates: +Z is the face normal or bore axis; +X is
   * the reference direction of a line interface. The source declares this frame.
   */
  var frame:AssemblyFrame;
}

typedef FoundationDatumScheme = {
  var id:String;
  var foundationId:String;
  var primary:FoundationDatum;
  var secondary:FoundationDatum;
  var tertiary:FoundationDatum;
}

/** Source-provided reference inventory, not a second geometry representation. */
typedef FoundationDatumSources = {
  var bodyFaces:Array<String>;
  var featureFaces:Map<String, Array<String>>;
  var insertInterfaces:Map<String, Array<String>>;
  var insertHoles:Map<String, Array<String>>;
  var unsupportedFeatures:Map<String, String>;
}

typedef FoundationDatumInsert = {
  var id:String;
  var pose:AssemblyFrame;
  var holes:Array<InsertHole>;
  var interfaces:Array<InterfaceRequirement>;
}

typedef UnresolvedFoundationDatum = {
  var datumId:String;
  var featureId:String;
  var reason:String;
}

class FoundationDatums {
  public static function copy(scheme:FoundationDatumScheme):FoundationDatumScheme return snapshot(record(scheme));

  public static function snapshot(raw:std.json.JsonValue):FoundationDatumScheme {
    final obj = CastingRecordCodec.requireObject(raw, "foundation datum scheme");
    CastingRecordCodec.jsonFields(obj, ["id", "foundationId", "primary", "secondary", "tertiary"]);
    final id = CastingRecordCodec.jsonString(obj, "id");
    final foundation = CastingRecordCodec.jsonString(obj, "foundationId");
    CastingFeatureCodec.identifier(id);
    CastingFeatureCodec.identifier(foundation);
    final p = CastingRecordCodec.jsonField(obj, "primary");
    final s = CastingRecordCodec.jsonField(obj, "secondary");
    final t = CastingRecordCodec.jsonField(obj, "tertiary");
    final result:FoundationDatumScheme = {
      id: id,
      foundationId: foundation,
      primary: readDatum(p ?? std.json.JsonValue.Null),
      secondary: readDatum(s ?? std.json.JsonValue.Null),
      tertiary: readDatum(t ?? std.json.JsonValue.Null)
    };
    final ids:Array<String> = [];
    for (datum in ordered(result)) {
      if (ids.contains(datum.id)) throw "Duplicate foundation datum: " + datum.id;
      ids.push(datum.id);
    }
    return result;
  }

  public static function record(scheme:FoundationDatumScheme):std.json.JsonValue {
    final s = scheme;
    return materia.project.CanonicalJson.toJsonValue({
      id: s.id,
      foundationId: s.foundationId,
      primary: datumRecord(s.primary),
      secondary: datumRecord(s.secondary),
      tertiary: datumRecord(s.tertiary)
    });
  }

  /** Datum order is semantic and never sorted alphabetically. */
  public static function ordered(s:FoundationDatumScheme):Array<FoundationDatum> return [
    s.primary,
    s.secondary,
    s.tertiary
  ];

  /** Resolve IDs against the source's exact supported boundary records. This does
   * not qualify the availability or accuracy of a physical datum contact patch.
   * Non-prismatic feature boundaries stay explicitly unresolved, never boxified.
   */
  public static function sourceInventory(envelope:Array<CastingPrism>,
      features:Array<CastingFeature>,
      inserts:Array<FoundationDatumInsert>):FoundationDatumSources {
    final result:FoundationDatumSources = {
      bodyFaces: [],
      featureFaces: [],
      insertInterfaces: [],
      insertHoles: [],
      unsupportedFeatures: []
    };
    for (face in CastingCavities.boundary(envelope)) {
      if (!result.bodyFaces.contains(face.id)) result.bodyFaces.push(face.id);
    }
    for (cavity in CastingCavities.derive(envelope, features)) {
      switch cavity.geometry {
        case Prisms(pieces):
          final ids:Array<String> = [];
          for (face in CastingCavities.boundary(pieces)) {
            if (!ids.contains(face.id)) ids.push(face.id);
          }
          std.Comparison.sort(ids);
          result.featureFaces.set(cavity.featureId, ids);
        case SolidIntersection(_, _, _):
          result.unsupportedFeatures.set(cavity.featureId,
            "Exact non-prismatic feature-face references require native resolution");
        case UnsupportedGeometry(reason):
          result.unsupportedFeatures.set(cavity.featureId, reason);
      }
    }
    for (insert in inserts) {
      CastingFeatureCodec.identifier(insert.id);
      CastingRecordCodec.frame(insert.pose);
      if (result.insertHoles.exists(insert.id)) throw "Duplicate datum source insert: " + insert.id;
      result.insertHoles.set(insert.id, [for (hole in InsertHole.InsertHoleCodec
        .snapshot(materia.project.CanonicalJson.toJsonValue(insert.holes))) hole.id]);
      result.insertInterfaces.set(insert.id,
        [for (requirement in InterfaceRequirements.copy(insert.interfaces)) requirement.id]);
    }
    std.Comparison.sort(result.bodyFaces);
    return result;
  }

  public static function validateReferences(scheme:FoundationDatumScheme,
      sources:FoundationDatumSources,
      requirements:Array<InterfaceRequirement>):Array<UnresolvedFoundationDatum> {
    final s = copy(scheme);
    final unresolved:Array<UnresolvedFoundationDatum> = [];
    for (d in ordered(s)) {
      final found = switch d.reference {
        case BodyFace(face):
          sources.bodyFaces.contains(face);
        case FeatureFace(feature, face):
          if (sources.unsupportedFeatures.exists(feature)) {
            unresolved.push({datumId: d.id, featureId: feature, reason: sources.unsupportedFeatures.get(feature)});
            true;
          } else {
            contains(sources.featureFaces, feature, face);
          }
        case InsertInterface(insert, face):
          contains(sources.insertInterfaces, insert, face);
        case InsertHole(insert, hole):
          contains(sources.insertHoles, insert, hole);
      };
      if (!found) throw "Unknown foundation datum reference: " + d.id;
    }
    validateRequirementReferences(s, requirements);
    return unresolved;
  }

  public static function validateSource(scheme:FoundationDatumScheme,
      envelope:Array<CastingPrism>,
      features:Array<CastingFeature>,
      inserts:Array<FoundationDatumInsert>,
      interfaces:Array<InterfaceRequirement>):Array<UnresolvedFoundationDatum> {
    final inventory = sourceInventory(envelope, features, inserts);
    final result = validateReferences(scheme, inventory, interfaces);
    // Interface IDs belong to their owning insert, not one flattened ID space.
    for (insert in inserts) validateRequirementReferences(scheme, insert.interfaces);
    FoundationDatumGeometry.validate(scheme, envelope, features, inserts);
    return result;
  }

  static function validateRequirementReferences(scheme:FoundationDatumScheme,
      requirements:Array<InterfaceRequirement>):Void {
    final ids = [for (datum in ordered(scheme)) datum.id];
    for (requirement in InterfaceRequirements.copy(requirements)) {
      if (!ids.contains(requirement.datumReference))
        throw "Interface refers to an undeclared foundation datum: " + requirement.id;
    }
  }

  static function contains(inventory:Map<String, Array<String>>, owner:String, feature:String):Bool {
    final values = inventory.get(owner);
    return values != null && values.contains(feature);
  }

  static function readDatum(raw:std.json.JsonValue):FoundationDatum {
    final obj = CastingRecordCodec.requireObject(raw, "foundation datum");
    CastingRecordCodec.jsonFields(obj, ["id", "reference", "frame"]);
    final id = CastingRecordCodec.jsonString(obj, "id");
    CastingFeatureCodec.identifier(id);
    final refRaw = CastingRecordCodec.jsonField(obj, "reference");
    return {
      id: id,
      reference: readReference(refRaw ?? std.json.JsonValue.Null),
      frame: CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(obj, "frame"))
    };
  }

  static function datumRecord(d:FoundationDatum):std.json.JsonValue {
    materia.assembly.AssemblyCodec.validateFrame(d.frame);
    return materia.project.CanonicalJson.toJsonValue({
      id: d.id,
      reference: referenceRecord(d.reference),
      frame: materia.assembly.AssemblyFrames.record(d.frame)
    });
  }

  static function readReference(raw:std.json.JsonValue):DatumReference {
    final obj = CastingRecordCodec.requireObject(raw, "foundation datum reference");
    final result = switch CastingRecordCodec.jsonString(obj, "kind") {
      case "body-face":
        CastingRecordCodec.jsonFields(obj, ["kind", "faceId"]);
        BodyFace(CastingRecordCodec.jsonString(obj, "faceId"));
      case "feature-face":
        CastingRecordCodec.jsonFields(obj, ["kind", "featureId", "faceId"]);
        FeatureFace(CastingRecordCodec.jsonString(obj, "featureId"), CastingRecordCodec.jsonString(obj, "faceId"));
      case "insert-interface":
        CastingRecordCodec.jsonFields(obj, ["kind", "insertId", "interfaceId"]);
        InsertInterface(CastingRecordCodec.jsonString(obj, "insertId"),
          CastingRecordCodec.jsonString(obj, "interfaceId"));
      case "insert-hole":
        CastingRecordCodec.jsonFields(obj, ["kind", "insertId", "holeId"]);
        InsertHole(CastingRecordCodec.jsonString(obj, "insertId"), CastingRecordCodec.jsonString(obj, "holeId"));
      default:
        throw "Unknown foundation datum reference kind";
    };
    referenceRecord(result);
    return result;
  }

  public static function referenceRecord(reference:DatumReference):std.json.JsonValue return switch reference {
    case BodyFace(face):
      CastingFeatureCodec.identifier(face);
      materia.project.CanonicalJson.toJsonValue({kind: "body-face", faceId: face});
    case FeatureFace(feature, face):
      for (id in [feature, face]) CastingFeatureCodec.identifier(id);
      materia.project.CanonicalJson.toJsonValue({kind: "feature-face", featureId: feature, faceId: face});
    case InsertInterface(insert, face):
      for (id in [insert, face]) CastingFeatureCodec.identifier(id);
      materia.project.CanonicalJson.toJsonValue({kind: "insert-interface", insertId: insert, interfaceId: face});
    case InsertHole(insert, hole):
      for (id in [insert, hole]) CastingFeatureCodec.identifier(id);
      materia.project.CanonicalJson.toJsonValue({kind: "insert-hole", insertId: insert, holeId: hole});
  };
}
