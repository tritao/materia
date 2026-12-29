package materia.cad.parametric;

import materia.cad.ir.SolidEdit;
import materia.cad.ir.SolidEdit.FaceChoice;
import materia.cad.ir.SolidEdit.SolidEdits;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.SolidFeatureRecord;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.DatumSketchFeature;
import materia.cad.parametric.features.DefinitionOutputFeature;
import materia.cad.parametric.features.ExternalGeometry;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FaceFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.ImportedShapeFeature;
import materia.cad.parametric.features.LevelBoxFeature;
import materia.cad.parametric.features.LevelExtrudeFeature;
import materia.cad.parametric.features.MirrorFeature;
import materia.cad.parametric.features.PinnedAssetFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.RevolveFeature;
import materia.cad.parametric.features.RotationFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.features.SolidEditFeature;
import materia.cad.parametric.features.ToolCollectionFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SolverSettings;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import std.json.JsonObject;
import std.wire.JsonWire;
import std.wire.WireFailure;

/**
 * Typed `@:wire` codecs for CadKit's profile, solid and placement features: sketches (constrained, simple and on a datum),
 * imported STEP, face, extrude, pocket, revolve, fillet, chamfer, rotation, mirror, boolean, level-driven boxes and
 * extrusions, definition outputs and tool collections.
 */
class SolidFeatureTypes {
  public static function codecs():Array<FeatureCodec> return [
    ConstrainedSketchCodec(),
    SketchCodec(),
    DatumSketchCodec(),
    LevelExtrudeCodec(),
    LevelBoxCodec(),
    ImportedStepCodec(),
    PinnedAssetCodec(),
    FaceCodec(),
    ExtrudeCodec(),
    PocketCodec(),
    RevolveCodec(),
    FilletCodec(),
    SolidEditCodec(),
    ChamferCodec(),
    RotationCodec(),
    MirrorCodec(),
    BooleanCodec(),
    DefinitionOutputCodec(),
    ToolCollectionCodec()
  ];

  public static function toVector(v:Vector):AssemblyVector return AssemblyVector(v.x, v.y, v.z);

  public static function fromVector(v:AssemblyVector):Vector return Vector(v.x, v.y, v.z);

  public static function toPlane(p:Plane):SolidPlaneRecord
    return {origin: toVector(p.origin), xDirection: toVector(p.xDirection), normal: toVector(p.normal)};

  public static function fromPlane(p:SolidPlaneRecord):Plane
    return Plane(fromVector(p.origin), fromVector(p.xDirection), fromVector(p.normal));

  public static function toElementRef(r:ElementReference):SolidElementRefRecord
    return {document: r.documentId.value, element: r.elementId.value};

  public static function fromElementRef(r:SolidElementRefRecord, context:FeatureCodecContext):ElementReference
    return context.resolveElementReference(r.document, r.element);

  public static function toSelection(selection:Null<SelectionRecipe>):Null<SolidSelectionRecord>
    return selection == null ? null : {
      kind: selection.kind,
      geometry: selection.geometry,
      parallel: selection.parallel == null ? null : toVector(selection.parallel),
      position: selection.position,
      axis: toVector(selection.axis),
      expectedCount: selection.expectedCount,
      tolerance: selection.tolerance,
      picks: selection.selectionSet == null ? null : [for (member in selection.selectionSet.members())
        {name: member.elementName ?? throw ParametricError("Missing edge name"), geometry: member.geometry}],
      elementName: selection.elementName
    };

  public static function fromSelection(record:Null<SolidSelectionRecord>):Null<SelectionRecipe>
    return record == null ? null : SelectionRecipe(record.kind, record.geometry,
      record.parallel == null ? null : fromVector(record.parallel), record.position, fromVector(record.axis),
      record.expectedCount, {
        tolerance: record.tolerance,
        elementName: record.elementName,
        selectionSet: record.picks == null ? null : SelectionSet([for (pick in record.picks)
          SelectionRecipe("edge", pick.geometry, null, "all", null, 1, {elementName: pick.name})])
      });

  public static function encodeEdges(references:Array<TopologyReference>):Null<Array<SolidFingerprintRecord>> {
    if (references.length == 0) return null;
    final result:Array<SolidFingerprintRecord> = [];
    for (reference in references) {
      final fp = DocumentCodec.toFingerprintRecord(reference.fingerprintData());
      if (fp != null) result.push(fp);
    }
    return result;
  }

  public static function decodeEdges(records:Null<Array<SolidFingerprintRecord>>):Null<Array<TopologyFingerprint>> {
    if (records == null) return null;
    if (records.length == 0) throw ParametricError("document edge selection must not be empty");
    return [for (record in records) DocumentCodec.fromFingerprintRecord(record, CadKit.ShapeKind.Edge)];
  }
}

/** Shared parts: no owned references, the row named by the type. */
private class SolidCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw ParametricError("codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class SketchCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "sketch";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final sketch = feature as? SketchFeature
      ?? throw ParametricError('expected sketch feature, got ${feature.serializationType()}');
    final record:SketchRecord = {
      profile: sketch.profile,
      width: sketch.width.value,
      height: sketch.height.value,
      plane: SolidFeatureTypes.toPlane(sketch.plane),
      radius: sketch.radius?.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:SketchRecord = switch JsonWire.decode<SketchRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return SketchFeature(data.profile, data.width, data.height, SolidFeatureTypes.fromPlane(data.plane),
      data.radius ?? 0);
  }
}

private class DatumSketchCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "datum-sketch";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final sketch = feature as? DatumSketchFeature
      ?? throw ParametricError('expected datum-sketch feature, got ${feature.serializationType()}');
    final record:DatumSketchRecord = {
      profile: sketch.profile,
      width: sketch.width.value,
      height: sketch.height.value,
      offset: sketch.offset.value,
      datum: SolidFeatureTypes.toElementRef(sketch.datum)
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:DatumSketchRecord = switch JsonWire.decode<DatumSketchRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return DatumSketchFeature(data.profile, data.width, data.height,
      SolidFeatureTypes.fromElementRef(data.datum, context), data.offset);
  }
}

private class LevelExtrudeCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "level-extrude";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final extrusion = feature as? LevelExtrudeFeature
      ?? throw ParametricError('expected level-extrude feature, got ${feature.serializationType()}');
    final record:LevelExtrudeRecord = {
      source: context.featureId(extrusion.source),
      base: SolidFeatureTypes.toElementRef(extrusion.base),
      top: SolidFeatureTypes.toElementRef(extrusion.top),
      baseOffset: extrusion.baseOffset.value,
      topOffset: extrusion.topOffset.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:LevelExtrudeRecord = switch JsonWire.decode<LevelExtrudeRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return LevelExtrudeFeature(context.feature(data.source), SolidFeatureTypes.fromElementRef(data.base, context),
      SolidFeatureTypes.fromElementRef(data.top, context), data.baseOffset, data.topOffset);
  }
}

private class LevelBoxCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "level-box";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final wall = feature as? LevelBoxFeature
      ?? throw ParametricError('expected level-box feature, got ${feature.serializationType()}');
    final record:LevelBoxRecord = {
      width: wall.width.value,
      depth: wall.depth.value,
      base: SolidFeatureTypes.toElementRef(wall.base),
      top: SolidFeatureTypes.toElementRef(wall.top),
      baseOffset: wall.baseOffset.value,
      topOffset: wall.topOffset.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:LevelBoxRecord = switch JsonWire.decode<LevelBoxRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return LevelBoxFeature(data.width, data.depth, SolidFeatureTypes.fromElementRef(data.base, context),
      SolidFeatureTypes.fromElementRef(data.top, context), data.baseOffset, data.topOffset);
  }
}

private class ImportedStepCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "imported-step";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final imported = feature as? ImportedShapeFeature
      ?? throw ParametricError('expected imported-step feature, got ${feature.serializationType()}');
    final record:ImportedStepRecord = {stepText: imported.stepText};
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:ImportedStepRecord = switch JsonWire.decode<ImportedStepRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return ImportedShapeFeature(data.stepText);
  }
}

private class PinnedAssetCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "pinned-asset";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final asset = feature as? PinnedAssetFeature
      ?? throw ParametricError('expected pinned-asset feature, got ${feature.serializationType()}');
    final record:PinnedAssetRecord = {library: asset.library, sha256: asset.sha256, solids: asset.solids};
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:PinnedAssetRecord = switch JsonWire.decode<PinnedAssetRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return PinnedAssetFeature(data.library, data.sha256, data.solids);
  }
}

private class FaceCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "face";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final face = feature as? FaceFeature
      ?? throw ParametricError('expected face feature, got ${feature.serializationType()}');
    final record:FaceRecord = {
      source: context.featureId(face.source),
      index: face.index,
      fingerprint: DocumentCodec.toFingerprintRecord(face.fingerprintData())
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:FaceRecord = switch JsonWire.decode<FaceRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return FaceFeature(context.feature(data.source), data.index,
      data.fingerprint == null ? null : DocumentCodec.fromFingerprintRecord(data.fingerprint, CadKit.ShapeKind.Face));
  }
}

private class ExtrudeCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "extrude";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final extrude = feature as? ExtrudeFeature
      ?? throw ParametricError('expected extrude feature, got ${feature.serializationType()}');
    final record:ExtrudeRecord = {
      source: context.featureId(extrude.source),
      x: extrude.x.value,
      y: extrude.y.value,
      z: extrude.z.value,
      amount: extrude.amount?.value,
      reversed: extrude.reversed,
      symmetric: extrude.symmetric
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:ExtrudeRecord = switch JsonWire.decode<ExtrudeRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final source = context.feature(data.source);
    if (data.amount == null) return ExtrudeFeature(source, data.x, data.y, data.z);
    return ExtrudeFeature.along(source, data.amount, Vector(data.x, data.y, data.z), data.reversed,
      data.symmetric);
  }
}

private class PocketCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "pocket";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final pocket = feature as? PocketFeature
      ?? throw ParametricError('expected pocket feature, got ${feature.serializationType()}');
    final record:PocketRecord = {
      target: context.featureId(pocket.target),
      profile: context.featureId(pocket.profile),
      mode: pocket.mode,
      depth: pocket.depth.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:PocketRecord = switch JsonWire.decode<PocketRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return PocketFeature(context.feature(data.target), context.feature(data.profile), data.mode, data.depth);
  }
}

private class RevolveCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "revolve";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final revolve = feature as? RevolveFeature
      ?? throw ParametricError('expected revolve feature, got ${feature.serializationType()}');
    final record:RevolveRecord = {
      source: context.featureId(revolve.source),
      originX: revolve.originX.value,
      originY: revolve.originY.value,
      originZ: revolve.originZ.value,
      axisX: revolve.axisX.value,
      axisY: revolve.axisY.value,
      axisZ: revolve.axisZ.value,
      angle: revolve.angle.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:RevolveRecord = switch JsonWire.decode<RevolveRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return RevolveFeature(context.feature(data.source), Vector(data.originX, data.originY, data.originZ),
      Vector(data.axisX, data.axisY, data.axisZ), data.angle);
  }
}

private class FilletCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "fillet";

  override public function ownedReferences(feature:Feature):Array<TopologyReference> {
    final fillet = feature as? FilletFeature
      ?? throw ParametricError('expected fillet feature, got ${feature.serializationType()}');
    return fillet.edgeReferences;
  }

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final fillet = feature as? FilletFeature
      ?? throw ParametricError('expected fillet feature, got ${feature.serializationType()}');
    final record:EdgeFinishRecord = {
      source: context.featureId(fillet.source),
      size: fillet.radius.value,
      selection: SolidFeatureTypes.toSelection(fillet.selection),
      edges: SolidFeatureTypes.encodeEdges(fillet.edgeReferences)
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:EdgeFinishRecord = switch JsonWire.decode<EdgeFinishRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return FilletFeature(context.feature(data.source), data.size, null,
      SolidFeatureTypes.decodeEdges(data.edges), SolidFeatureTypes.fromSelection(data.selection));
  }
}

private class SolidEditCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "solidEdit";

  static function record(source:Int, kind:String, ?faces:FaceChoice, ?distance:Float,
      ?law:Array<RadiusStopRecord>, ?selection:SolidSelectionRecord):SolidEditRecord return {source: source,
    kind: kind,
    faces: switch faces {
      case Picked(names): names;
      default: null;
    },
      madeBy: switch faces {
    case MadeBy(tag): tag;
    default: null;
  },
    selector: switch faces {
    case Selected(selector, _): selector;
    default: null;
  },
    radius: switch faces {
    case Selected(_, radius): radius;
    default: null;
  },
    distance: distance,
    law: law,
    selection: selection};

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? SolidEditFeature
      ?? throw ParametricError('expected solid edit feature, got ${feature.serializationType()}');
    final source = context.featureId(value.source);
    final data = switch value.edit {
      case DeleteFaces(faces): record(source, "delete_face", faces);
      case OffsetFaces(faces, distance): record(source, "offset_face", faces, distance);
      case FullRound(center, sides): record(source, "full_round", Picked([center].concat(sides)));
      case VariableFillet(law): record(source, "variable_fillet", null, null,
        [for (stop in law) {u: stop.u, radius: stop.radius}], SolidFeatureTypes.toSelection(value.selection));
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(data));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:SolidEditRecord = switch JsonWire.decode<SolidEditRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final edit = switch decodeEdit(data) {
      case Ok(value): value;
      case Err(reason): throw ParametricError('solid edit: $reason');
    };
    return SolidEditFeature(context.feature(data.source), edit, SolidFeatureTypes.fromSelection(data.selection));
  }

  static function decodeEdit(data:SolidEditRecord):Result<SolidEdit, String> {
    final names = data.faces ?? [];
    switch data.kind {
      case "full_round": return SolidEdits.resolveFullRound(names[0], names.slice(1));
      case "variable_fillet":
        final law = data.law ?? [];
        if (law.length < 2) return Err("a radius law needs two or more stops");
        return SolidEdits.resolveRadiusLaw(law[0].radius, law[law.length - 1].radius,
          [for (stop in law.slice(1, law.length - 1)) {u: stop.u, radius: stop.radius}]);
      default:
    }
    final faces = try SolidEdits.resolveFaces({
      faces: data.faces,
      indices: null,
      madeBy: data.madeBy,
      selector: data.selector,
      radius: data.radius
    });
    return switch data.kind {
      case "delete_face": Ok(DeleteFaces(faces));
      case "offset_face": SolidEdits.resolveOffset(faces, data.distance);
      default: Err('unknown kind "${data.kind}"');
    };
  }
}

private class ChamferCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "chamfer";

  override public function ownedReferences(feature:Feature):Array<TopologyReference> {
    final chamfer = feature as? ChamferFeature
      ?? throw ParametricError('expected chamfer feature, got ${feature.serializationType()}');
    return chamfer.edgeReferences;
  }

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final chamfer = feature as? ChamferFeature
      ?? throw ParametricError('expected chamfer feature, got ${feature.serializationType()}');
    final record:EdgeFinishRecord = {
      source: context.featureId(chamfer.source),
      size: chamfer.distance.value,
      selection: SolidFeatureTypes.toSelection(chamfer.selection),
      edges: SolidFeatureTypes.encodeEdges(chamfer.edgeReferences)
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:EdgeFinishRecord = switch JsonWire.decode<EdgeFinishRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return ChamferFeature(context.feature(data.source), data.size, null,
      SolidFeatureTypes.decodeEdges(data.edges), SolidFeatureTypes.fromSelection(data.selection));
  }
}

private class RotationCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "rotation";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final rotation = feature as? RotationFeature
      ?? throw ParametricError('expected rotation feature, got ${feature.serializationType()}');
    final record:RotationRecord = {
      source: context.featureId(rotation.source),
      pivot: SolidFeatureTypes.toVector(rotation.pivot),
      axis: SolidFeatureTypes.toVector(rotation.axis),
      angle: rotation.angle.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:RotationRecord = switch JsonWire.decode<RotationRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return RotationFeature(context.feature(data.source), SolidFeatureTypes.fromVector(data.pivot),
      SolidFeatureTypes.fromVector(data.axis), data.angle);
  }
}

private class MirrorCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "mirror";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final mirror = feature as? MirrorFeature
      ?? throw ParametricError('expected mirror feature, got ${feature.serializationType()}');
    final record:MirrorRecord = {
      source: context.featureId(mirror.source),
      planeOrigin: SolidFeatureTypes.toVector(mirror.planeOrigin),
      planeNormal: SolidFeatureTypes.toVector(mirror.planeNormal),
      mode: mirror.mode
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:MirrorRecord = switch JsonWire.decode<MirrorRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return MirrorFeature(context.feature(data.source), SolidFeatureTypes.fromVector(data.planeOrigin),
      SolidFeatureTypes.fromVector(data.planeNormal), data.mode);
  }
}

private class BooleanCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "boolean";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? BooleanFeature
      ?? throw ParametricError('expected boolean feature, got ${feature.serializationType()}');
    final operation = switch value.operation {
      case Fuse: "fuse";
      case Cut: "cut";
      case Common: "common";
    };
    final record:BooleanRecord = {
      first: context.featureId(value.first),
      second: context.featureId(value.second),
      operation: operation
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:BooleanRecord = switch JsonWire.decode<BooleanRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    final operation = switch data.operation {
      case "fuse": BooleanOperation.Fuse;
      case "cut": BooleanOperation.Cut;
      case "common": BooleanOperation.Common;
      case other: throw ParametricError("unsupported boolean operation: " + other);
    };
    return BooleanFeature(context.feature(data.first), context.feature(data.second), operation);
  }
}

private class DefinitionOutputCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "definition-output";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final output = feature as? DefinitionOutputFeature
      ?? throw ParametricError('expected definition-output feature, got ${feature.serializationType()}');
    final record:DefinitionOutputRecord = {
      instance: SolidFeatureTypes.toElementRef(output.instance),
      output: output.outputName
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:DefinitionOutputRecord =
      switch JsonWire.decode<DefinitionOutputRecord>(DocumentCodec.wireObjectText(raw)) {
        case Ok(value): value;
        case Err(error): throw WireFailure(error);
      };
    return DefinitionOutputFeature(SolidFeatureTypes.fromElementRef(data.instance, context), data.output);
  }
}

private class ToolCollectionCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "tool-collection";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final collection = feature as? ToolCollectionFeature
      ?? throw ParametricError('expected tool-collection feature, got ${feature.serializationType()}');
    final record:ToolCollectionRecord = {
      tools: [for (tool in collection.tools) context.featureId(tool)],
      labels: collection.labels.copy()
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:ToolCollectionRecord = switch JsonWire.decode<ToolCollectionRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    return ToolCollectionFeature([for (id in data.tools) context.feature(id)], data.labels);
  }
}

private class ConstrainedSketchCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "constrained-sketch";

  override public function ownedReferences(feature:Feature):Array<TopologyReference> {
    final selectedSketch = feature as? ConstrainedSketchFeature
      ?? throw ParametricError('expected constrained-sketch feature, got ${feature.serializationType()}');
    final references:Array<TopologyReference> = [];
    if (selectedSketch.supportFaceReference != null) references.push(selectedSketch.supportFaceReference);
    for (external in selectedSketch.externals()) {
      final linked = external.reference;
      if (linked != null) references.push(linked);
    }
    return references;
  }

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    final value = feature as? ConstrainedSketchFeature
      ?? throw ParametricError('expected constrained-sketch feature, got ${feature.serializationType()}');
    final sketch = value.sketch();
    final constraints:Array<SketchConstraintRecord> = [];
    for (constraint in sketch.constraints()) {
      var number = constraint.value;
      // A driving dimension saves its current value, in the sketch's units.
      if (!constraint.reference && SketchConstraint.isLengthDimension(constraint.kind))
        number = UnitConversion.fromCanonical(value.dimension(constraint.id).value, ParameterKind.Length, sketch.units);
      else if (!constraint.reference && constraint.kind == "angle") number = value.dimension(constraint.id).value;
      constraints.push({
        id: constraint.id,
        kind: constraint.kind,
        first: constraint.first,
        second: constraint.second,
        third: constraint.third,
        value: number,
        reference: constraint.reference,
        inactive: constraint.inactive
      });
    }
    final entities:Array<SketchEntityRecord> = [for (entity in sketch.entities()) {
      id: entity.id,
      kind: entity.kind,
      first: entity.first,
      second: entity.second,
      third: entity.third,
      fourth: entity.fourth,
      radius: entity.radius,
      clockwise: entity.clockwise,
      construction: entity.construction,
      controls: entity.kind == "spline" ? entity.controls.copy() : null,
      degree: entity.kind == "spline" ? entity.degree : 0
    }];
    final externals = value.externals();
    final externalRecords:Null<Array<SketchExternalRecord>> = externals.length == 0
      ? null : [for (external in externals) {
        final reference = external.reference;
        final fingerprint = reference?.fingerprintData() ?? external.fingerprint;
        {
          id: external.id,
          kind: external.kind,
          shape: external.shape,
          source: external.source == null ? null : context.featureId(external.source),
          mode: external.mode,
          axis: external.axis,
          fingerprint: DocumentCodec.toFingerprintRecord(fingerprint),
          group: external.group
        };
      }];
    final regions = value.selectedRegions();
    final record:ConstrainedSketchRecord = {
      units: sketch.units,
      plane: SolidFeatureTypes.toPlane(sketch.plane),
      settings: {
        tolerance: sketch.settings.tolerance,
        rankTolerance: sketch.settings.rankTolerance,
        maxIterations: sketch.settings.maxIterations,
        initialDamping: sketch.settings.initialDamping
      },
      points: [for (point in sketch.points()) {id: point.id, x: point.x, y: point.y}],
      entities: entities,
      constraints: constraints,
      support: value.support == null ? null : context.featureId(value.support),
      supportSelection: SolidFeatureTypes.toSelection(value.supportSelection),
      supportFaceFingerprint: value.supportFaceReference == null ? null
        : DocumentCodec.toFingerprintRecord(value.supportFaceReference.fingerprintData()),
      supportXDirection: value.supportXDirection == null ? null : SolidFeatureTypes.toVector(value.supportXDirection),
      supportOffset: value.supportOffset,
      supportFlipped: value.supportFlipped,
      openPath: value.openPath ? true : null,
      regions: regions?.copy(),
      patterns: [for (p in sketch.patterns()) {
        id: p.id,
        count: p.count,
        members: p.members.copy(),
        links: p.links.copy(),
        helpers: p.helpers.copy()
      }],
      externals: externalRecords
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    final data:ConstrainedSketchRecord =
      switch JsonWire.decode<ConstrainedSketchRecord>(DocumentCodec.wireObjectText(raw)) {
        case Ok(value): value;
        case Err(error): throw WireFailure(error);
      };
    final sketch = ConstrainedSketch(SolidFeatureTypes.fromPlane(data.plane), data.units,
      SolverSettings(data.settings.tolerance, data.settings.rankTolerance, data.settings.maxIterations,
      data.settings.initialDamping));
    for (point in data.points) sketch.addPoint(SketchPoint(point.id, point.x, point.y));
    for (entity in data.entities) {
      sketch.addEntity(switch entity.kind {
        case "line": SketchEntity.line(entity.id, entity.first, entity.second ?? "", entity.construction);
        case "circle": SketchEntity.circle(entity.id, entity.first, entity.radius, entity.construction);
        case "arc": SketchEntity.arc(entity.id, entity.first, entity.second ?? "", entity.third ?? "",
          entity.clockwise, entity.construction);
        case "spline": SketchEntity.spline(entity.id, entity.controls ?? [], entity.degree, entity.construction);
        case "conic": SketchEntity.conic(entity.id, entity.first, entity.second ?? "", entity.third ?? "",
          entity.radius, entity.construction);
        case "ellipse": SketchEntity.ellipse(entity.id, entity.first, entity.second ?? "", entity.radius,
          entity.construction);
        case "ellipseArc": SketchEntity.ellipseArc(entity.id, entity.first, entity.second ?? "", entity.radius,
          entity.third ?? "", entity.fourth ?? "", {
            clockwise: entity.clockwise,
            construction: entity.construction
          });
        case _: throw ParametricError("unsupported constrained sketch entity");
      });
    }
    for (item in data.constraints) {
      final constraint = SketchConstraint.raw(item.id, item.kind, item.first, item.second, item.third, item.value);
      final restored = item.reference ? constraint.asReference() : constraint;
      sketch.addConstraint(item.inactive ? restored.asInactive() : restored);
    }
    if (data.patterns != null) {
      for (p in data.patterns)
        sketch.addPattern(materia.cad.sketch.SketchPattern(p.id, p.count, p.members, p.links, p.helpers));
    }
    var feature:ConstrainedSketchFeature;
    if (data.support == null) {
      feature = ConstrainedSketchFeature(sketch, {openPath: data.openPath == true});
    } else {
      final xDir = data.supportXDirection;
      if (xDir == null) throw ParametricError("document field is missing: supportXDirection");
      feature = ConstrainedSketchFeature(sketch, {
        support: context.feature(data.support),
        selection: SolidFeatureTypes.fromSelection(data.supportSelection),
        xDirection: SolidFeatureTypes.fromVector(xDir),
        offset: data.supportOffset,
        flipped: data.supportFlipped,
        savedFaceFingerprint: data.supportFaceFingerprint == null ? null
          : DocumentCodec.fromFingerprintRecord(data.supportFaceFingerprint, CadKit.ShapeKind.Face),
        openPath: data.openPath == true
      });
    }
    if (data.regions != null) feature.restoreRegionSelection(data.regions);
    if (data.externals != null) {
      final externals:Array<ExternalGeometry> = [
        for (external in data.externals) ExternalGeometry(external.id, external.kind, external.shape,
          external.source == null ? null : context.feature(external.source), external.mode, {
            axis: external.axis,
            fingerprint: external.fingerprint == null ? null : DocumentCodec.fromFingerprintRecord(external.fingerprint,
              external.kind == "vertex" ? CadKit.ShapeKind.Vertex : CadKit.ShapeKind.Edge),
            group: external.group
          })
      ];
      feature.restoreExternals(externals);
    }
    return feature;
  }
}
