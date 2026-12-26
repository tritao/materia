package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.SolidFeatureRecord;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.DatumSketchFeature;
import cadkit.parametric.features.DefinitionOutputFeature;
import cadkit.parametric.features.ExternalGeometry;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FaceFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.ImportedShapeFeature;
import cadkit.parametric.features.LevelBoxFeature;
import cadkit.parametric.features.LevelExtrudeFeature;
import cadkit.parametric.features.MirrorFeature;
import cadkit.parametric.features.PinnedAssetFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.RotationFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.parametric.features.ToolCollectionFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolverSettings;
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
    new ConstrainedSketchCodec(),
    new SketchCodec(),
    new DatumSketchCodec(),
    new LevelExtrudeCodec(),
    new LevelBoxCodec(),
    new ImportedStepCodec(),
    new PinnedAssetCodec(),
    new FaceCodec(),
    new ExtrudeCodec(),
    new PocketCodec(),
    new RevolveCodec(),
    new FilletCodec(),
    new ChamferCodec(),
    new RotationCodec(),
    new MirrorCodec(),
    new BooleanCodec(),
    new DefinitionOutputCodec(),
    new ToolCollectionCodec()
  ];

  public static function toVector(v:Vector):AssemblyVector return new AssemblyVector(v.x, v.y, v.z);

  public static function fromVector(v:AssemblyVector):Vector return new Vector(v.x, v.y, v.z);

  public static function toPlane(p:Plane):SolidPlaneRecord
    return {origin: toVector(p.origin), xDirection: toVector(p.xDirection), normal: toVector(p.normal)};

  public static function fromPlane(p:SolidPlaneRecord):Plane
    return new Plane(fromVector(p.origin), fromVector(p.xDirection), fromVector(p.normal));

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
        {name: member.elementName ?? throw new ParametricError("Missing edge name"), geometry: member.geometry}],
      elementName: selection.elementName
    };

  public static function fromSelection(record:Null<SolidSelectionRecord>):Null<SelectionRecipe>
    return record == null ? null : new SelectionRecipe(record.kind, record.geometry,
      record.parallel == null ? null : fromVector(record.parallel), record.position, fromVector(record.axis),
      record.expectedCount, record.tolerance, record.elementName,
      record.picks == null ? null : new SelectionSet([for (pick in record.picks)
      new SelectionRecipe("edge", pick.geometry, elementName: pick.name)]));

  public static function encodeEdges(references:Array<TopologyReference>):Null<Array<SolidFingerprintRecord>> {
    if (references.length == 0) return null;
    var result:Array<SolidFingerprintRecord> = [];
    for (reference in references) {
      var fp = DocumentCodec.toFingerprintRecord(reference.fingerprintData());
      if (fp != null) result.push(fp);
    }
    return result;
  }

  public static function decodeEdges(records:Null<Array<SolidFingerprintRecord>>):Null<Array<TopologyFingerprint>> {
    if (records == null) return null;
    if (records.length == 0) throw new ParametricError("document edge selection must not be empty");
    return [for (record in records) DocumentCodec.fromFingerprintRecord(record, CadKit.ShapeKind.Edge)];
  }
}

/** Shared parts: no owned references, the row named by the type. */
private class SolidCodec implements FeatureCodec {
  public function new() {}

  public function type():String throw new ParametricError("codec without a type");

  public function encode(feature:Feature, context:FeatureCodecContext):JsonObject
    throw new ParametricError("unsupported");

  public function decode(data:JsonObject, context:FeatureCodecContext):Feature
    throw new ParametricError("unsupported");

  public function ownedReferences(feature:Feature):Array<TopologyReference> return [];

  public function defaultLabel(feature:Feature):String return type();
}

private class SketchCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "sketch";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var sketch = feature as? SketchFeature
      ?? throw new ParametricError('expected sketch feature, got ${feature.serializationType()}');
    var record:SketchRecord = {
      profile: sketch.profile,
      width: sketch.width.value,
      height: sketch.height.value,
      plane: SolidFeatureTypes.toPlane(sketch.plane),
      radius: sketch.radius == null ? null : sketch.radius.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:SketchRecord = switch JsonWire.decode<SketchRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new SketchFeature(data.profile, data.width, data.height, SolidFeatureTypes.fromPlane(data.plane),
      data.radius ?? 0);
  }
}

private class DatumSketchCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "datum-sketch";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var sketch = feature as? DatumSketchFeature
      ?? throw new ParametricError('expected datum-sketch feature, got ${feature.serializationType()}');
    var record:DatumSketchRecord = {
      profile: sketch.profile,
      width: sketch.width.value,
      height: sketch.height.value,
      offset: sketch.offset.value,
      datum: SolidFeatureTypes.toElementRef(sketch.datum)
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:DatumSketchRecord = switch JsonWire.decode<DatumSketchRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new DatumSketchFeature(data.profile, data.width, data.height,
      SolidFeatureTypes.fromElementRef(data.datum, context), data.offset);
  }
}

private class LevelExtrudeCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "level-extrude";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var extrusion = feature as? LevelExtrudeFeature
      ?? throw new ParametricError('expected level-extrude feature, got ${feature.serializationType()}');
    var record:LevelExtrudeRecord = {
      source: context.featureId(extrusion.source),
      base: SolidFeatureTypes.toElementRef(extrusion.base),
      top: SolidFeatureTypes.toElementRef(extrusion.top),
      baseOffset: extrusion.baseOffset.value,
      topOffset: extrusion.topOffset.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:LevelExtrudeRecord = switch JsonWire.decode<LevelExtrudeRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new LevelExtrudeFeature(context.feature(data.source), SolidFeatureTypes.fromElementRef(data.base, context),
      SolidFeatureTypes.fromElementRef(data.top, context), data.baseOffset, data.topOffset);
  }
}

private class LevelBoxCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "level-box";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var wall = feature as? LevelBoxFeature
      ?? throw new ParametricError('expected level-box feature, got ${feature.serializationType()}');
    var record:LevelBoxRecord = {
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
    var data:LevelBoxRecord = switch JsonWire.decode<LevelBoxRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new LevelBoxFeature(data.width, data.depth, SolidFeatureTypes.fromElementRef(data.base, context),
      SolidFeatureTypes.fromElementRef(data.top, context), data.baseOffset, data.topOffset);
  }
}

private class ImportedStepCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "imported-step";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var imported = feature as? ImportedShapeFeature
      ?? throw new ParametricError('expected imported-step feature, got ${feature.serializationType()}');
    var record:ImportedStepRecord = {stepText: imported.stepText};
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:ImportedStepRecord = switch JsonWire.decode<ImportedStepRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new ImportedShapeFeature(data.stepText);
  }
}

private class PinnedAssetCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "pinned-asset";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var asset = feature as? PinnedAssetFeature
      ?? throw new ParametricError('expected pinned-asset feature, got ${feature.serializationType()}');
    var record:PinnedAssetRecord = {library: asset.library, sha256: asset.sha256, solids: asset.solids};
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:PinnedAssetRecord = switch JsonWire.decode<PinnedAssetRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new PinnedAssetFeature(data.library, data.sha256, data.solids);
  }
}

private class FaceCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "face";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var face = feature as? FaceFeature
      ?? throw new ParametricError('expected face feature, got ${feature.serializationType()}');
    var record:FaceRecord = {
      source: context.featureId(face.source),
      index: face.index,
      fingerprint: DocumentCodec.toFingerprintRecord(face.fingerprintData())
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:FaceRecord = switch JsonWire.decode<FaceRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new FaceFeature(context.feature(data.source), data.index,
      data.fingerprint == null ? null : DocumentCodec.fromFingerprintRecord(data.fingerprint, CadKit.ShapeKind.Face));
  }
}

private class ExtrudeCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "extrude";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var extrude = feature as? ExtrudeFeature
      ?? throw new ParametricError('expected extrude feature, got ${feature.serializationType()}');
    var record:ExtrudeRecord = {
      source: context.featureId(extrude.source),
      x: extrude.x.value,
      y: extrude.y.value,
      z: extrude.z.value,
      amount: extrude.amount == null ? null : extrude.amount.value,
      reversed: extrude.reversed,
      symmetric: extrude.symmetric
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:ExtrudeRecord = switch JsonWire.decode<ExtrudeRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    var source = context.feature(data.source);
    if (data.amount == null) return new ExtrudeFeature(source, data.x, data.y, data.z);
    return ExtrudeFeature.along(source, data.amount, new Vector(data.x, data.y, data.z), data.reversed,
      data.symmetric);
  }
}

private class PocketCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "pocket";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var pocket = feature as? PocketFeature
      ?? throw new ParametricError('expected pocket feature, got ${feature.serializationType()}');
    var record:PocketRecord = {
      target: context.featureId(pocket.target),
      profile: context.featureId(pocket.profile),
      mode: pocket.mode,
      depth: pocket.depth.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:PocketRecord = switch JsonWire.decode<PocketRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new PocketFeature(context.feature(data.target), context.feature(data.profile), data.mode, data.depth);
  }
}

private class RevolveCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "revolve";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var revolve = feature as? RevolveFeature
      ?? throw new ParametricError('expected revolve feature, got ${feature.serializationType()}');
    var record:RevolveRecord = {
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
    var data:RevolveRecord = switch JsonWire.decode<RevolveRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new RevolveFeature(context.feature(data.source), data.originX, data.originY, data.originZ, data.axisX,
      data.axisY, data.axisZ, data.angle);
  }
}

private class FilletCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "fillet";

  override public function ownedReferences(feature:Feature):Array<TopologyReference> {
    var fillet = feature as? FilletFeature
      ?? throw new ParametricError('expected fillet feature, got ${feature.serializationType()}');
    return fillet.edgeReferences;
  }

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var fillet = feature as? FilletFeature
      ?? throw new ParametricError('expected fillet feature, got ${feature.serializationType()}');
    var record:EdgeFinishRecord = {
      source: context.featureId(fillet.source),
      size: fillet.radius.value,
      selection: SolidFeatureTypes.toSelection(fillet.selection),
      edges: SolidFeatureTypes.encodeEdges(fillet.edgeReferences)
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:EdgeFinishRecord = switch JsonWire.decode<EdgeFinishRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new FilletFeature(context.feature(data.source), data.size, null,
      SolidFeatureTypes.decodeEdges(data.edges), SolidFeatureTypes.fromSelection(data.selection));
  }
}

private class ChamferCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "chamfer";

  override public function ownedReferences(feature:Feature):Array<TopologyReference> {
    var chamfer = feature as? ChamferFeature
      ?? throw new ParametricError('expected chamfer feature, got ${feature.serializationType()}');
    return chamfer.edgeReferences;
  }

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var chamfer = feature as? ChamferFeature
      ?? throw new ParametricError('expected chamfer feature, got ${feature.serializationType()}');
    var record:EdgeFinishRecord = {
      source: context.featureId(chamfer.source),
      size: chamfer.distance.value,
      selection: SolidFeatureTypes.toSelection(chamfer.selection),
      edges: SolidFeatureTypes.encodeEdges(chamfer.edgeReferences)
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:EdgeFinishRecord = switch JsonWire.decode<EdgeFinishRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new ChamferFeature(context.feature(data.source), data.size, null,
      SolidFeatureTypes.decodeEdges(data.edges), SolidFeatureTypes.fromSelection(data.selection));
  }
}

private class RotationCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "rotation";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var rotation = feature as? RotationFeature
      ?? throw new ParametricError('expected rotation feature, got ${feature.serializationType()}');
    var record:RotationRecord = {
      source: context.featureId(rotation.source),
      pivot: SolidFeatureTypes.toVector(rotation.pivot),
      axis: SolidFeatureTypes.toVector(rotation.axis),
      angle: rotation.angle.value
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:RotationRecord = switch JsonWire.decode<RotationRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new RotationFeature(context.feature(data.source), SolidFeatureTypes.fromVector(data.pivot),
      SolidFeatureTypes.fromVector(data.axis), data.angle);
  }
}

private class MirrorCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "mirror";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var mirror = feature as? MirrorFeature
      ?? throw new ParametricError('expected mirror feature, got ${feature.serializationType()}');
    var record:MirrorRecord = {
      source: context.featureId(mirror.source),
      planeOrigin: SolidFeatureTypes.toVector(mirror.planeOrigin),
      planeNormal: SolidFeatureTypes.toVector(mirror.planeNormal),
      mode: mirror.mode
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:MirrorRecord = switch JsonWire.decode<MirrorRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new MirrorFeature(context.feature(data.source), SolidFeatureTypes.fromVector(data.planeOrigin),
      SolidFeatureTypes.fromVector(data.planeNormal), data.mode);
  }
}

private class BooleanCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "boolean";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? BooleanFeature
      ?? throw new ParametricError('expected boolean feature, got ${feature.serializationType()}');
    var operation = switch value.operation {
      case Fuse: "fuse";
      case Cut: "cut";
      case Common: "common";
    };
    var record:BooleanRecord = {
      first: context.featureId(value.first),
      second: context.featureId(value.second),
      operation: operation
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:BooleanRecord = switch JsonWire.decode<BooleanRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    var operation = switch data.operation {
      case "fuse": BooleanOperation.Fuse;
      case "cut": BooleanOperation.Cut;
      case "common": BooleanOperation.Common;
      case other: throw new ParametricError("unsupported boolean operation: " + other);
    };
    return new BooleanFeature(context.feature(data.first), context.feature(data.second), operation);
  }
}

private class DefinitionOutputCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "definition-output";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var output = feature as? DefinitionOutputFeature
      ?? throw new ParametricError('expected definition-output feature, got ${feature.serializationType()}');
    var record:DefinitionOutputRecord = {
      instance: SolidFeatureTypes.toElementRef(output.instance),
      output: output.outputName
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:DefinitionOutputRecord =
      switch JsonWire.decode<DefinitionOutputRecord>(DocumentCodec.wireObjectText(raw)) {
        case Ok(value): value;
        case Err(error): throw new WireFailure(error);
      };
    return new DefinitionOutputFeature(SolidFeatureTypes.fromElementRef(data.instance, context), data.output);
  }
}

private class ToolCollectionCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "tool-collection";

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var collection = feature as? ToolCollectionFeature
      ?? throw new ParametricError('expected tool-collection feature, got ${feature.serializationType()}');
    var record:ToolCollectionRecord = {
      tools: [for (tool in collection.tools) context.featureId(tool)],
      labels: collection.labels.copy()
    };
    return DocumentCodec.parseJsonObject(JsonWire.encode(record));
  }

  override public function decode(raw:JsonObject, context:FeatureCodecContext):Feature {
    var data:ToolCollectionRecord = switch JsonWire.decode<ToolCollectionRecord>(DocumentCodec.wireObjectText(raw)) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    return new ToolCollectionFeature([for (id in data.tools) context.feature(id)], data.labels);
  }
}

private class ConstrainedSketchCodec extends SolidCodec {
  public function new() super();

  override public function type():String return "constrained-sketch";

  override public function ownedReferences(feature:Feature):Array<TopologyReference> {
    var selectedSketch = feature as? ConstrainedSketchFeature
      ?? throw new ParametricError('expected constrained-sketch feature, got ${feature.serializationType()}');
    var references:Array<TopologyReference> = [];
    if (selectedSketch.supportFaceReference != null) references.push(selectedSketch.supportFaceReference);
    for (external in selectedSketch.externals()) {
      var linked = external.reference;
      if (linked != null) references.push(linked);
    }
    return references;
  }

  override public function encode(feature:Feature, context:FeatureCodecContext):JsonObject {
    var value = feature as? ConstrainedSketchFeature
      ?? throw new ParametricError('expected constrained-sketch feature, got ${feature.serializationType()}');
    var sketch = value.sketch();
    var constraints:Array<SketchConstraintRecord> = [];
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
    var entities:Array<SketchEntityRecord> = [for (entity in sketch.entities()) {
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
    var externals = value.externals();
    var externalRecords:Null<Array<SketchExternalRecord>> = externals.length == 0
      ? null : [for (external in externals) {
        var reference = external.reference;
        var fingerprint = reference == null ? external.fingerprint : reference.fingerprintData();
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
    var regions = value.selectedRegions();
    var record:ConstrainedSketchRecord = {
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
      regions: regions == null ? null : regions.copy(),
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
    var data:ConstrainedSketchRecord =
      switch JsonWire.decode<ConstrainedSketchRecord>(DocumentCodec.wireObjectText(raw)) {
        case Ok(value): value;
        case Err(error): throw new WireFailure(error);
      };
    var sketch = new ConstrainedSketch(SolidFeatureTypes.fromPlane(data.plane), data.units,
      new SolverSettings(data.settings.tolerance, data.settings.rankTolerance, data.settings.maxIterations,
      data.settings.initialDamping));
    for (point in data.points) sketch.addPoint(new SketchPoint(point.id, point.x, point.y));
    for (entity in data.entities) sketch.addEntity(switch entity.kind {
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
        entity.third ?? "", entity.fourth ?? "", entity.clockwise, entity.construction);
      case _: throw new ParametricError("unsupported constrained sketch entity");
    });
    for (item in data.constraints) {
      var constraint = SketchConstraint.raw(item.id, item.kind, item.first, item.second, item.third, item.value);
      var restored = item.reference ? constraint.asReference() : constraint;
      sketch.addConstraint(item.inactive ? restored.asInactive() : restored);
    }
    if (data.patterns != null) for (p in data.patterns)
      sketch.addPattern(new cadkit.sketch.SketchPattern(p.id, p.count, p.members, p.links, p.helpers));
    var feature:ConstrainedSketchFeature;
    if (data.support == null) {
      feature = new ConstrainedSketchFeature(sketch, openPath: data.openPath == true);
    } else {
      var xDir = data.supportXDirection;
      if (xDir == null) throw new ParametricError("document field is missing: supportXDirection");
      feature = new ConstrainedSketchFeature(sketch, context.feature(data.support),
        SolidFeatureTypes.fromSelection(data.supportSelection), SolidFeatureTypes.fromVector(xDir),
        data.supportOffset, data.supportFlipped, null,
        data.supportFaceFingerprint == null ? null
        : DocumentCodec.fromFingerprintRecord(data.supportFaceFingerprint, CadKit.ShapeKind.Face),
        data.openPath == true);
    }
    if (data.regions != null) feature.restoreRegionSelection(data.regions);
    if (data.externals != null) {
      var externals:Array<ExternalGeometry> = [
        for (external in data.externals) new ExternalGeometry(external.id, external.kind, external.shape,
          external.source == null ? null : context.feature(external.source), external.mode, external.axis,
          external.fingerprint == null ? null : DocumentCodec.fromFingerprintRecord(external.fingerprint,
          external.kind == "vertex" ? CadKit.ShapeKind.Vertex : CadKit.ShapeKind.Edge), external.group)
      ];
      feature.restoreExternals(externals);
    }
    return feature;
  }
}
