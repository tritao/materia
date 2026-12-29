package materia.cad.parametric;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxonCompiler.DatumAxisData;
import materia.cad.parametric.DocumentHxonCompiler.FeatureEntry;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.PartHxonExtension.PartHxonBuildResult;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.ir.HxonSketchLowerer;
import materia.cad.ir.PartBodyTable;
import materia.cad.ir.PartBodyTable.PartBodyScope;
import materia.cad.ir.PartBodyTable.SplitBodyNames;
import materia.cad.ir.PartFeatureSemantics;
import materia.spatial.Millimetres;
import std.document.Block;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxonPath;

/** An authored feature block and the label of the body that encloses it. */
typedef FeatureNode = {
  final node:Block;
  final path:String;
  final bodyName:Null<String>;
}

/** What one compilation of a part knows so far, and how one block finds the features it refers to. */
class DocumentHxonCompileContext {
  internal final part:HxonPart;
  internal final entriesByPath = Map<String, FeatureEntry>();
  internal final entriesByBlockId = Map<String, FeatureEntry>();
  internal final featureLookup = Map<String, Feature>();
  internal final nodeLookup = Map<String, FeatureNode>();
  internal final datumPlanes = Map<String, Plane>();
  internal final datumAxes = Map<String, DatumAxisData>();
  internal final datumPathsDone = Map<String, Bool>();
  internal final projectedSketches:Array<ConstrainedSketchFeature> = [];
  // Every solid is known to the body table by the path of the block that made it.
  internal final bodyTable = PartBodyTable();
  internal final solidByKey = Map<String, Feature>();
  final keyBySolid = Map<Int, String>();

  // What the block being compiled does to the bodies; saved while it compiles one it refers to.
  internal var scope = PartBodyScope();
  internal var takenKey:Null<String> = null;
  internal var spentKeys:Array<String> = [];
  internal var splitHalf:Null<{feature:Feature, names:SplitBodyNames}> = null;

  /** Compiles one block; set by the compiler, which orders the blocks by their references. */
  internal var compileRecord:(FeatureNode) -> Void = _ -> {};

  internal function new(internal final binding:Binding<HxonPart>, internal final mmPerUnit:Float,
      internal final cadDoc:Document, internal final assetStore:Null<AssetStore>) {
    part = binding.value;
  }

  internal function mm(length:Millimetres):Float return length.value / mmPerUnit;

  internal function mmOpt(length:Null<Millimetres>):Null<Float> return length == null ? null : mm(length);

  internal function point(x:Millimetres, y:Millimetres, z:Millimetres):Vector return Vector(mm(x), mm(y), mm(z));

  internal function keyOf(block:Block):String return binding.key(block) ?? HxonPath.blockPath(block);

  internal function compileByRef(key:String, owner:String):Feature {
    final existing = featureLookup.get(key);
    if (existing != null) return existing;
    final targetRec = nodeLookup.get(key);
    if (targetRec == null) throw ParametricError('Unknown feature reference "$key" in $owner');
    compileRecord(targetRec);
    return resolveFeature(key, owner);
  }

  /** The feature already compiled under `key`. */
  internal function resolveFeature(key:String, owner:String):Feature {
    final found = featureLookup.get(key);
    if (found != null) return found;
    throw ParametricError('Unknown feature reference "$key" in $owner');
  }

  internal function profileInput(key:String, owner:String, allowPath:Bool = false):Feature {
    final source = compileByRef(key, owner);
    if (!allowPath && source is ConstrainedSketchFeature && source.openPath)
      throw ParametricError("This operation requires a closed section");
    if (!(source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature))
      throw ParametricError('$owner requires a sketch or profile');
    return source;
  }

  internal function solidInput(key:String, owner:String):Feature {
    final source = compileByRef(key, owner);
    if (source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature)
      throw ParametricError('$owner requires a solid source');
    return source;
  }

  internal function addSolid(key:String, feature:Feature):Void {
    solidByKey.set(key, feature);
    keyBySolid.set(feature.id.toInt(), key);
  }

  /** Record that the current feature uses up `solid`, and works on it if it is the first. */
  internal function spendSolid(solid:Feature):Feature {
    final key = keyBySolid.get(solid.id.toInt());
    if (key != null) {
      if (takenKey == null) takenKey = key;
      spentKeys.push(key);
    }
    return solid;
  }

  /** The solid an operation works on: the one `ref` names, or the current one of the body it works in. */
  internal function bodySolid(ref:Null<String>, owner:String, splitsBoth:Bool = false):Feature {
    final named = ref == null || ref == "" ? null : solidInput(ref, owner);
    final refKey = named == null ? null : keyBySolid.get(named.id.toInt());
    if (named != null && refKey == null) return named;
    final key = switch splitsBoth ? bodyTable.selectForSplit(scope, refKey) : bodyTable.select(scope, refKey) {
      case Ok(found): found;
      case Err(reason) if (named == null): throw ParametricError('$owner requires a target solid. $reason');
      case Err(reason): throw ParametricError('$owner: $reason');
    };
    return spendSolid(solidByKey.get(key) ?? throw ParametricError('$owner requires a target solid'));
  }

  /** The tag of the faces the feature `key` makes: those of its tool, if it has one. */
  internal function makerTag(key:Null<String>, owner:String):Null<String> {
    if (key == null) return null;
    final maker = solidInput(key, owner);
    final made = entriesByBlockId.get(key);
    return Document.tagOf(made == null ? maker : made.editableFeature);
  }

  internal function bodyHead(name:String, owner:String):Feature {
    final key = bodyTable.head(name);
    final solid = key == null ? null : solidByKey.get(key);
    return solid
      ?? throw ParametricError('$owner: no body is named "$name" (bodies: ${bodyTable.names().join(", ")})');
  }

  function compileDatum(key:String, kind:String, noun:String, owner:String):Void {
    final targetRec = nodeLookup.get(key);
    if (targetRec == null || targetRec.node.kind != kind) throw ParametricError('Unknown $noun "$key" in $owner');
    compileRecord(targetRec);
  }

  internal function datumPlaneByRef(key:String, owner:String):Plane {
    if (!datumPlanes.exists(key)) compileDatum(key, "datumPlane", "datum plane", owner);
    return datumPlanes.get(key)
      ?? throw ParametricError('Datum plane "$key" is inactive or unresolved in $owner');
  }

  internal function workplane(datum:Null<String>, plane:String, origin:Vector, owner:String):Plane {
    return datum == null ? resolvePlane(plane, origin)
      : HxonPartGraph.offsetPlane(datumPlaneByRef(datum, '$owner datum_plane'), origin.x, origin.y, origin.z);
  }

  /** The axis `datum` names, or else the one `axis` and `origin` give. */
  internal function axisFrame(datum:Null<String>, axis:Array<Float>, origin:Vector, owner:String):DatumAxisData {
    if (datum == null) return {origin: origin, direction: HxonPartGraph.requireVector(axis, '$owner axis')};
    if (!datumAxes.exists(datum)) compileDatum(datum, "datumAxis", "datum axis", '$owner datum_axis');
    return datumAxes.get(datum)
      ?? throw ParametricError('Datum axis "$datum" is inactive or unresolved in $owner datum_axis');
  }

  internal function sketchPrimitive(node:Block, owner:String, atXY:Bool):PartFeatureSemantics.ResolvedSketchPrimitive2D
    return valid(HxonSketchLowerer.resolveSketchNodePrimitive(binding.model, node, keyOf(node), atXY, mmPerUnit),
      '$owner: ');

  internal function bound<T>(index:Map<String, T>, kind:String, path:String):T
    return index.get(path) ?? throw ParametricError('Missing bound $kind at $path');

  /** What `result` holds; its error, after `prefix`, fails the document. */
  internal function valid<T>(result:Result<T, String>, prefix:String = ""):T {
    return switch result {
      case Ok(value): value;
      case Err(reason): throw ParametricError(prefix + reason);
    };
  }

  /** What a block compiled to: `tool` is the feature to edit when the output is another. */
  internal function step(header:BlockHeader, active:Bool, output:Feature, ?tool:Feature,
      solid:Bool = true):PartHxonBuildResult return {
        header: header,
        outputFeature: output,
        editableFeature: tool ?? output,
        isActive: active,
        isSolid: solid
      };

  internal function toBooleanOperation(op:materia.cad.ir.PartFeatureSemantics.PartBooleanOp):BooleanOperation
    return switch op {
      case Fuse: BooleanOperation.Fuse;
      case Cut: BooleanOperation.Cut;
      case Common: BooleanOperation.Common;
    };

  function resolvePlane(name:String, origin:Vector):Plane {
    final basis = valid(PartFeatureSemantics.resolvePlaneBasis(name));
    return Plane(origin, Vector(basis.xx, basis.xy, basis.xz), Vector(basis.nx, basis.ny, basis.nz));
  }
}
