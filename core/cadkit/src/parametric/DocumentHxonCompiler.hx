package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxonSchema.HxonPartShell;
import cadkit.parametric.DocumentHxonSchema.HxonPartChamfer;
import cadkit.parametric.DocumentHxonSchema.HxonPartFillet;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartBody;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.ImportFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.LinearPatternFeature;
import cadkit.parametric.features.PolarPatternFeature;
import cadkit.parametric.features.MirrorFeature;
import cadkit.parametric.features.ShellFeature;
import cadkit.parametric.features.DraftFeature;
import cadkit.parametric.features.SweepFeature;
import cadkit.parametric.features.LoftFeature;
import cadkit.parametric.features.HelixFeature;
import cadkit.parametric.features.RibFeature;
import cadkit.parametric.features.SplitFeature;
import cadkit.parametric.features.ThreadFeature;
import cadkit.parametric.features.SketchFeature;
import cadkit.parametric.features.ToolCollectionFeature;
import cadkit.ir.HxonLowererValues;
import cadkit.ir.PartBodyTable;
import cadkit.ir.PartBodyTable.PartBodyMetadata;
import cadkit.ir.PartBodyTable.PartBodyScope;
import cadkit.ir.PartBodyTable.SplitBodyNames;
import cadkit.ir.PartFeatureSemantics;
import spatialkit.LengthUnit;
import spatialkit.Millimetres;
import std.document.Block;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxonPath;

typedef FeatureEntry = {
  final kind:String;
  final path:String;
  final blockId:Null<String>;
  final label:String;
  final outputFeature:Feature;
  final editableFeature:Feature;
  final bodyName:Null<String>;
  final solid:Bool;
  /** The negative half of a split that keeps both; `outputFeature` is the positive one. */
  final ?negativeHalf:Feature;
}

/** One finished body of a part and the feature that produced its solid. */
typedef BodyOutput = {
  final name:String;
  final output:Feature;
  final metadata:PartBodyMetadata;
}

typedef DatumAxisData = {
  final origin:Vector;
  final direction:Vector;
}

typedef CompileOutput = {
  final document:Document;
  final mmPerUnit:Float;
  final entriesByPath:Map<String, FeatureEntry>;
  final entriesByBlockId:Map<String, FeatureEntry>;
  final elementsByBodyId:Map<String, Element>;
  final bodies:Array<BodyOutput>;
  final datumPlanes:Map<String, Plane>;
  final datumAxes:Map<String, DatumAxisData>;
  final hasProjections:Bool;
}

class DocumentHxonCompiler {
  /** The solid an operation modifies, or null for one that starts a new solid. */
  internal static function baseSolid(feature:Feature, ?extensions:Array<PartHxonExtension>):Null<Feature> {
    if (feature is BooleanFeature) return feature.first;
    if (feature is PocketFeature) return feature.target;
    if (feature is FilletFeature) return feature.source;
    if (feature is LinearPatternFeature) return feature.source;
    if (feature is PolarPatternFeature) return feature.source;
    if (feature is ShellFeature) return feature.source;
    if (feature is DraftFeature) return feature.source;
    if (feature is MirrorFeature) return feature.source;
    if (feature is SplitFeature) return feature.target;
    if (feature is ChamferFeature) return feature.source;
    if (feature is ThreadFeature && feature.target != null) return feature.target;
    if (extensions != null) {
      for (ext in extensions) {
        final base = ext.baseSolid(feature);
        if (base != null) return base;
      }
    }
    return null;
  }

  static function visibleOutput(feature:Feature, ?extensions:Array<PartHxonExtension>):Feature {
    var current = feature;
    while (!current.active) {
      current = baseSolid(current, extensions)
        ?? throw ParametricError("Cannot suppress the output without a base solid");
    }
    return current;
  }

  internal static function compile(binding:Binding<HxonPart>, ?onFailure:(String) -> Void,
      ?producer:String, ?extensions:Array<PartHxonExtension>,
      ?assetStore:AssetStore):Result<CompileOutput, String> {
    final part = binding.value;
    final metresPerUnit = try {
      LengthUnit.metresPerUnit(part.length_unit);
    } catch (error:Exception) {
      return Err('part "${labelOf(part.header)}" invalid length_unit "${part.length_unit}": ${error.message}');
    };
    final mmPerUnit = metresPerUnit * 1000.0;

    // Resolve typed bindings independently of the source order used for history.
    final imports = featureIndex(part.imports, part.body, body -> body.imports, item -> item.header);
    final sketches = featureIndex(part.sketch, part.body, body -> body.sketch, item -> item.header);
    final datumPlaneDefs = featureIndex(part.datumPlane, part.body, body -> body.datumPlane, item -> item.header);
    final datumAxisDefs = featureIndex(part.datumAxis, part.body, body -> body.datumAxis, item -> item.header);
    final constrained = featureIndex(part.constrained, part.body, body -> body.constrained, item -> item.header);
    final profiles = featureIndex(part.profile, part.body, body -> body.profile, item -> item.header);
    final blocks = featureIndex(part.block, part.body, body -> body.block, item -> item.header);
    final cylinders = featureIndex(part.cylinder, part.body, body -> body.cylinder, item -> item.header);
    final extrudes = featureIndex(part.extrude, part.body, body -> body.extrude, item -> item.header);
    final revolves = featureIndex(part.revolve, part.body, body -> body.revolve, item -> item.header);
    final holes = featureIndex(part.hole, part.body, body -> body.hole, item -> item.header);
    final fillets = featureIndex(part.fillet, part.body, body -> body.fillet, item -> item.header);
    final chamfers = featureIndex(part.chamfer, part.body, body -> body.chamfer, item -> item.header);
    final booleans = featureIndex(part.boolean, part.body, body -> body.boolean, item -> item.header);
    final combines = featureIndex(part.combine, part.body, _ -> [], item -> item.header);
    final lines = featureIndex(part.linearPattern, part.body, body -> body.linearPattern, item -> item.header);
    final circles = featureIndex(part.circularPattern, part.body, body -> body.circularPattern, item -> item.header);
    final mirrors = featureIndex(part.mirror, part.body, body -> body.mirror, item -> item.header);
    final shells = featureIndex(part.shell, part.body, body -> body.shell, item -> item.header);
    final drafts = featureIndex(part.draft, part.body, body -> body.draft, item -> item.header);
    final sweeps = featureIndex(part.sweep, part.body, body -> body.sweep, item -> item.header);
    final lofts = featureIndex(part.loft, part.body, body -> body.loft, item -> item.header);
    final helices = featureIndex(part.helix, part.body, body -> body.helix, item -> item.header);
    final ribs = featureIndex(part.rib, part.body, body -> body.rib, item -> item.header);
    final threads = featureIndex(part.thread, part.body, body -> body.thread, item -> item.header);
    final splits = featureIndex(part.split, part.body, body -> body.split, item -> item.header);
    final extensionByKind = Map<String, PartHxonExtension>();
    if (extensions != null) {
      for (ext in extensions) {
        for (kind in ext.blockKinds()) {
          final existing = extensionByKind.get(kind);
          if (existing != null && existing != ext) {
            return Err('Duplicate PartHxonExtension handler for block kind "$kind": "${existing.id()}" and "${ext.id()}"');
          }
          extensionByKind.set(kind, ext);
        }
      }
    }
    final bodies = Map<String, HxonPartBody>();
    for (body in part.body) bodies.set(headerPath(body.header), body);

    final cadDoc = Document(null, true, part.length_unit);
    cadDoc.assetStore = assetStore;
    // The solids come from one checkpointed run; features it cannot do are evaluated here on top of them.
    final checkpoints = producer == null ? FeatureGraphCheckpoints.lower(binding, {documentNames: true}) : null;
    defer checkpoints?.close();
    if (checkpoints != null) cadDoc.checkpoints = checkpoints.documentShapes();
    defer cadDoc.checkpoints = Map();
    final entriesByPath = Map<String, FeatureEntry>();
    final entriesByBlockId = Map<String, FeatureEntry>();
    final featureLookup = Map<String, Feature>();
    final elementsByBodyId = Map<String, Element>();
    final datumPlanes = Map<String, Plane>();
    final datumAxes = Map<String, DatumAxisData>();
    final datumPathsDone = Map<String, Bool>();
    var lastSolidFeature:Null<Feature> = null;
    // Every solid is known to the body table by the path of the block that made it.
    final bodyTable = PartBodyTable();
    final solidByKey = Map<String, Feature>();
    final keyBySolid = Map<Int, String>();
    final bodyOutputs:Array<BodyOutput> = [];
    final projectedSketches:Array<ConstrainedSketchFeature> = [];

    // Collect every authored feature block with its enclosing body label so we can resolve
    // feature dependencies topologically (e.g. after StructureTransaction.Move appends a block).
    final nodesInOrder:Array<{node:Block, path:String, bodyName:Null<String>}> = [];
    final nodeLookup = Map<String, {node:Block, path:String, bodyName:Null<String>}>();
    final bodyNodes:Array<{block:Block, body:HxonPartBody, featurePaths:Array<String>}> = [];

    function registerNode(node:Block, bodyName:Null<String>):Void {
      final path = HxonPath.blockPath(node);
      final rec = {node: node, path: path, bodyName: bodyName};
      nodesInOrder.push(rec);
      final id = node.id;
      if (id != null) nodeLookup.set(id, rec);
    }

    final rootBlock = binding.document.roots[0];
    final keyOf = (block:Block) -> binding.key(block) ?? HxonPath.blockPath(block);
    final declaredBodies = PartBodyTable.declared(rootBlock, keyOf, binding.model);
    for (name => properties in declaredBodies) {
      _ = try PartBodyTable.parseName(name);
      bodyTable.describe(name, properties);
    }
    for (child in rootBlock.children) {
      if (child.kind == "param" || child.kind == "port" || child.kind == "facet") {
        continue;
      }
      if (child.kind == "body") {
        final bodyPath = HxonPath.blockPath(child);
        final bodyData = bodies.get(bodyPath);
        if (bodyData == null) return Err('Missing bound body at $bodyPath');
        final bodyLabel = PartBodyTable.labelOf(child);
        final featurePaths:Array<String> = [];
        for (featNode in child.children) {
          registerNode(featNode, bodyLabel);
          featurePaths.push(HxonPath.blockPath(featNode));
        }
        bodyNodes.push({block: child, body: bodyData, featurePaths: featurePaths});
        continue;
      }
      registerNode(child, null);
    }

    final visiting = Map<String, Bool>();
    final compiledSolids = Map<String, Bool>();
    var building:Null<String> = null;
    // What the feature being compiled does to the bodies; saved while it compiles one it refers to.
    var scope = PartBodyScope();
    var takenKey:Null<String> = null;
    var spentKeys:Array<String> = [];
    var splitHalf:Null<{feature:Feature, names:SplitBodyNames}> = null;

    try {
      var compileRecord:({node: Block, path: String, bodyName: Null<String>}) -> Void = _ -> {};
      function compileByRef(key:String, owner:String):Feature {
        final existing = featureLookup.get(key);
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key);
        if (targetRec == null) throw ParametricError('Unknown feature reference "$key" in $owner');
        compileRecord(targetRec);
        return resolveFeature(featureLookup, key, owner);
      }

      function profileInput(key:String, owner:String, allowPath:Bool = false):Feature {
        final source = compileByRef(key, owner);
        if (!allowPath && source is ConstrainedSketchFeature && source.openPath)
          throw ParametricError("This operation requires a closed section");
        if (!(source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature))
          throw ParametricError('$owner requires a sketch or profile');
        return source;
      }

      function solidInput(key:String, owner:String):Feature {
        final source = compileByRef(key, owner);
        if (source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature)
          throw ParametricError('$owner requires a solid source');
        return source;
      }

      function addSolid(key:String, feature:Feature):Void {
        solidByKey.set(key, feature);
        keyBySolid.set(feature.id.toInt(), key);
      }

      /** Record that the current feature uses up `solid`, and works on it if it is the first. */
      function spendSolid(solid:Feature):Feature {
        final key = keyBySolid.get(solid.id.toInt());
        if (key != null) {
          if (takenKey == null) takenKey = key;
          spentKeys.push(key);
        }
        return solid;
      }

      /** The solid an operation works on: the one `ref` names, or the current one of the body it works in. */
      function bodySolid(ref:Null<String>, owner:String, splitsBoth:Bool = false):Feature {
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

      function bodyHead(name:String, owner:String):Feature {
        final key = bodyTable.head(name);
        final solid = key == null ? null : solidByKey.get(key);
        return solid
          ?? throw ParametricError('$owner: no body is named "$name" (bodies: ${bodyTable.names().join(", ")})');
      }

      function datumPlaneByRef(key:String, owner:String):Plane {
        final existing = datumPlanes.get(key);
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key);
        if (targetRec == null || targetRec.node.kind != "datumPlane")
          throw ParametricError('Unknown datum plane "$key" in $owner');
        compileRecord(targetRec);
        final resolved = datumPlanes.get(key);
        if (resolved == null) throw ParametricError('Datum plane "$key" is inactive or unresolved in $owner');
        return resolved;
      }

      function datumAxisByRef(key:String, owner:String):DatumAxisData {
        final existing = datumAxes.get(key);
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key);
        if (targetRec == null || targetRec.node.kind != "datumAxis")
          throw ParametricError('Unknown datum axis "$key" in $owner');
        compileRecord(targetRec);
        final resolved = datumAxes.get(key);
        if (resolved == null) throw ParametricError('Datum axis "$key" is inactive or unresolved in $owner');
        return resolved;
      }

      compileRecord = function(rec:{node:Block, path:String, bodyName:Null<String>}):Void {
        if (entriesByPath.exists(rec.path) || datumPathsDone.exists(rec.path)) return;
        if (visiting.exists(rec.path)) throw ParametricError('Cyclic feature dependency involving ${rec.path}');
        visiting.set(rec.path, true);
        final previous = building;
        building = rec.node.id ?? rec.path;
        final node = rec.node;
        final path = rec.path;
        final bodyName = rec.bodyName;
        final nodeKey = keyOf(node);
        if (node.kind == "datumPlane") {
          final data = datumPlaneDefs.get(path);
          if (data == null) throw ParametricError('Missing bound datumPlane at $path');
          if (data.active) {
            final resolved = compileDatumPlane(data, node, path, mmPerUnit, cadDoc,
              (key, owner) -> compileByRef(key, owner).id, datumPlaneByRef);
            final id = data.header.id;
            if (id != null) datumPlanes.set(id, resolved);
            datumPlanes.set(path, resolved);
            _ = cadDoc.createReferencePlane(labelOf(data.header), resolved);
          }
          datumPathsDone.set(path, true);
          building = previous;
          visiting.remove(rec.path);
          return;
        }
        if (node.kind == "datumAxis") {
          final data = datumAxisDefs.get(path);
          if (data == null) throw ParametricError('Missing bound datumAxis at $path');
          if (data.active) {
            final axisData = HxonPartGraph.resolveDatumAxis(data, mmPerUnit)
              ?? throw ParametricError('datumAxis "${labelOf(data.header)}" direction requires 3 finite non-zero vector components');
            final id = data.header.id;
            if (id != null) datumAxes.set(id, axisData);
            datumAxes.set(path, axisData);
          }
          datumPathsDone.set(path, true);
          building = previous;
          visiting.remove(rec.path);
          return;
        }
        final outer = {scope: scope, takenKey: takenKey, spentKeys: spentKeys, splitHalf: splitHalf};
        final namedBody = node.field("body") == null ? null
          : switch PartBodyTable.parseName(HxonLowererValues.resolveText(binding.model, nodeKey + ".body", "")) {
            case Ok(name): name;
            case Err(reason): throw ParametricError('$path: $reason');
          };
        scope = PartBodyScope(namedBody, bodyName);
        takenKey = null;
        spentKeys = [];
        splitHalf = null;
        final built:Null<{
          final header:BlockHeader;
          final outputFeature:Feature;
          final editableFeature:Feature;
          final isActive:Bool;
          final isSolid:Bool;
        }> = switch node.kind {
          case "sketch":
            final data = sketches.get(path);
            if (data == null) throw ParametricError('Missing bound sketch at $path');
            final plane = data.datum_plane != null
              ? offsetPlane(datumPlaneByRef(data.datum_plane, 'sketch "$path" datum_plane'),
              data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit)
              : resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit);
            final outerPrim = resolveSketchPrim({
              profile: data.profile,
              cx: 0.0,
              cy: 0.0,
              width: toMmOpt(data.width, mmPerUnit),
              height: toMmOpt(data.height, mmPerUnit),
              length: toMmOpt(data.length, mmPerUnit),
              radius: toMmOpt(data.radius, mmPerUnit),
              diameter: toMmOpt(data.diameter, mmPerUnit),
              x1: toMmOpt(data.x1, mmPerUnit),
              y1: toMmOpt(data.y1, mmPerUnit),
              x2: toMmOpt(data.x2, mmPerUnit),
              y2: toMmOpt(data.y2, mmPerUnit),
              centerToCenter: data.center_to_center,
              sides: data.sides == null ? null : data.sides * 1.0,
              acrossFlats: toMmOpt(data.across_flats, mmPerUnit),
              inscribed: data.inscribed,
              circumscribed: data.circumscribed,
              rx: toMmOpt(data.rx, mmPerUnit),
              ry: toMmOpt(data.ry, mmPerUnit),
              majorRadius: toMmOpt(data.major_radius, mmPerUnit),
              minorRadius: toMmOpt(data.minor_radius, mmPerUnit),
              angleDeg: data.angle.value * (180.0 / Math.PI)
            }, 'sketch "${labelOf(data.header)}"');
            final cutouts:Array<PartFeatureSemantics.ResolvedSketchPrimitive2D> = [];
            for (cut in data.cutout) {
              if (!cut.active) continue;
              cutouts.push(resolveSketchPrim({
                profile: cut.profile,
                cx: cut.x.value / mmPerUnit,
                cy: cut.y.value / mmPerUnit,
                width: toMmOpt(cut.width, mmPerUnit),
                height: toMmOpt(cut.height, mmPerUnit),
                length: toMmOpt(cut.length, mmPerUnit),
                radius: toMmOpt(cut.radius, mmPerUnit),
                diameter: toMmOpt(cut.diameter, mmPerUnit),
                x1: toMmOpt(cut.x1, mmPerUnit),
                y1: toMmOpt(cut.y1, mmPerUnit),
                x2: toMmOpt(cut.x2, mmPerUnit),
                y2: toMmOpt(cut.y2, mmPerUnit),
                centerToCenter: cut.center_to_center,
                sides: cut.sides == null ? null : cut.sides * 1.0,
                acrossFlats: toMmOpt(cut.across_flats, mmPerUnit),
                inscribed: cut.inscribed,
                circumscribed: cut.circumscribed,
                rx: toMmOpt(cut.rx, mmPerUnit),
                ry: toMmOpt(cut.ry, mmPerUnit),
                majorRadius: toMmOpt(cut.major_radius, mmPerUnit),
                minorRadius: toMmOpt(cut.minor_radius, mmPerUnit),
                angleDeg: cut.angle.value * (180.0 / Math.PI)
              }, 'cutout "${labelOf(cut.header)}"'));
            }
            final hasSimpleLegacyParams = cutouts.length == 0
              && Math.abs(data.angle.value) <= 1e-12
              && data.length == null && data.diameter == null
              && data.x1 == null && data.y1 == null && data.x2 == null && data.y2 == null
              && !data.center_to_center
              && (data.profile == "rectangle" || data.profile == "rounded-rectangle"
              || data.profile == "circle" || data.profile == "slot")
              && data.width != null;
            final wVal = switch outerPrim {
              case PrimRect(_, _, w, _, _): w;
              case PrimRoundedRect(_, _, w, _, _, _): w;
              case PrimCircle(_, _, r): r;
              case PrimSlot(s): s.overallLength;
              case PrimPolygon(p): p.circumradius * 2.0;
              case PrimEllipse(e): e.rx * 2.0;
            };
            final hVal = switch outerPrim {
              case PrimRect(_, _, _, h, _): h;
              case PrimRoundedRect(_, _, _, h, _, _): h;
              case PrimCircle(_, _, _): 1.0;
              case PrimSlot(s): s.width;
              case PrimPolygon(p): p.circumradius * 2.0;
              case PrimEllipse(e): e.ry * 2.0;
            };
            final rVal = switch outerPrim {
              case PrimRoundedRect(_, _, _, _, r, _): r;
              default: 0.0;
            };
            final feat = cadDoc.add(SketchFeature(data.profile, wVal, hVal, plane, rVal,
              hasSimpleLegacyParams ? null : outerPrim, cutouts));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: false
            };
          case "constrained":
            final data = constrained.get(path);
            if (data == null) throw ParametricError('Missing bound constrained sketch at $path');
            final support = data.support;
            final axis = data.face_axis;
            if (support == null && (axis != null || data.face_name != null || node.field("face_position") != null))
              throw ParametricError("A face selector requires a sketch support");
            if (support != null && (axis == null || node.field("plane") != null || data.datum_plane != null
              || node.field("x") != null || node.field("y") != null || node.field("z") != null)) {
              throw ParametricError("An attached sketch requires face_axis and cannot specify a fixed plane or origin");
            }
            final attachment = if (support != null && axis != null) {
              final normal = resolveVector(axis, 'constrained "$path" face_axis');
              final source = compileByRef(support, 'constrained "$path" support');
              final recipe = HxonFaceSupport.recipe(normal, data.face_name, data.face_position,
                node.field("face_position") != null);
              {
                source: source, recipe: recipe, x: cadkit.sketch.FaceWorkplane.xForNormal(normal)
              };
            } else {
              null;
            }
            final projections = [for (p in data.projectEdge) {
              final key = p.header.id ?? throw ParametricError("Missing persistent ID on projectEdge");
              final source = compileByRef(p.source, 'projectEdge #$key');
              {
                key: key, source: source, recipe: HxonSketch.projectionRecipe(p)
              };
            }];
            if (attachment != null || projections.length > 0) cadDoc.recompute();
            final plane = if (attachment != null) cadkit.sketch.FaceWorkplane.resolve(attachment.source.currentShape()
              ?? throw ParametricError("Sketch support has no solid"), attachment.recipe, attachment.x, 0, false,
              EvaluationContext(cadDoc)) else if (data.datum_plane != null)
              offsetPlane(datumPlaneByRef(data.datum_plane, 'constrained "$path" datum_plane'),
              data.x.value / mmPerUnit, data.y.value / mmPerUnit,
              data.z.value / mmPerUnit) else resolvePlane(data.plane, data.x.value / mmPerUnit,
              data.y.value / mmPerUnit, data.z.value / mmPerUnit);
            final feat = cadDoc.add(HxonSketch.build(data, plane, part.length_unit, projections, attachment, node));
            if (projections.length > 0) projectedSketches.push(feat);
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: false
            };
          case "profile":
            final data = profiles.get(path);
            if (data == null) throw ParametricError('Missing bound profile at $path');
            if (data.vertex.length < 3)
              throw ParametricError('profile "${labelOf(data.header)}" requires at least 3 vertex blocks');
            final plane = data.datum_plane != null
              ? offsetPlane(datumPlaneByRef(data.datum_plane, 'profile "$path" datum_plane'),
              data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit)
              : resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit);
            final edges:Array<ProfileEdge> = [];
            for (i in 0...data.vertex.length) {
              final cur = data.vertex[i];
              final nxt = data.vertex[(i + 1) % data.vertex.length];
              final from = Vector(cur.u.value / mmPerUnit, cur.v.value / mmPerUnit, 0);
              final to = Vector(nxt.u.value / mmPerUnit, nxt.v.value / mmPerUnit, 0);
              edges.push(ProfileEdge.Named(HxonPath.slug(labelOf(cur.header)),
                ProfileEdge.Straight(from, to)));
            }
            final feat = cadDoc.add(ProfileFeature(edges, plane));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: false
            };
          case "block":
            final data = blocks.get(path);
            if (data == null) throw ParametricError('Missing bound block at $path');
            final normalizedAlign = [for (a in data.align) switch PartFeatureSemantics.parseAxisAlign(a) {
              case Ok(parsed): PartFeatureSemantics.axisAlignToken(parsed);
              case Err(reason): throw ParametricError(reason);
            }];
            final feat = cadDoc.add(BlockFeature(data.x.value / mmPerUnit,
              data.y.value / mmPerUnit,
              data.z.value / mmPerUnit,
              normalizedAlign));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "cylinder":
            final data = cylinders.get(path);
            if (data == null) throw ParametricError('Missing bound cylinder at $path');
            final datum = data.datum_axis == null ? null
              : datumAxisByRef(data.datum_axis, 'cylinder "${labelOf(data.header)}" datum_axis');
            final axis = datum != null ? datum.direction
              : resolveVector(data.axis, 'cylinder "${labelOf(data.header)}" axis');
            final origin = datum != null ? datum.origin : Vector(data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit,
              data.origin_z.value / mmPerUnit);
            final feat = cadDoc.add(CylinderAlongFeature(origin,
              axis,
              data.radius.value / mmPerUnit,
              data.from.value / mmPerUnit,
              data.to.value / mmPerUnit));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "import":
            final data = imports.get(path);
            if (data == null) throw ParametricError('Missing bound import at $path');
            final impLabel = labelOf(data.header);
            final spec = switch PartFeatureSemantics.resolveImportSpec({
              asset: data.asset,
              sha256: data.sha256,
              format: data.format,
              origin: data.origin,
              axis: data.axis,
              xAxis: data.x_axis,
              scale: data.scale,
              solid: data.solid,
              requireFullSha256: true
            }) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('import "$impLabel": $reason');
            };
            final feat = cadDoc.add(ImportFeature(spec.asset, spec.sha256, spec.format, {
              origin: Vector(spec.ox / mmPerUnit, spec.oy / mmPerUnit, spec.oz / mmPerUnit),
              xAxis: Vector(spec.xx, spec.xy, spec.xz),
              zAxis: Vector(spec.zx, spec.zy, spec.zz),
              scale: spec.scale,
              solid: spec.solid,
              assetStore: assetStore
            }));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "extrude":
            final data = extrudes.get(path);
            if (data == null) throw ParametricError('Missing bound extrude at $path');
            final extLabel = labelOf(data.header);
            final src = profileInput(data.source, 'extrude "$extLabel" source');
            final opMode = switch PartFeatureSemantics.resolveExtrudeOperation(data.operation,
              node.field("operation") != null, data.mode) {
                case Ok(v): v;
                case Err(reason): throw ParametricError('extrude "$extLabel": $reason');
              };
            final amountOpt:Null<Float> = data.amount == null ? null : data.amount.value / mmPerUnit;
            final distOpt:Null<Float> = data.distance == null ? null : data.distance.value / mmPerUnit;
            final extent = switch PartFeatureSemantics.resolveExtrudeExtent(amountOpt, distOpt, data.through_all) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('extrude "$extLabel": $reason');
            };
            final draftRad = switch PartFeatureSemantics.validateDraftAngleRad(data.draft.value, false) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('extrude "$extLabel" $reason');
            };
            final extrusion:{editable:Feature, output:Feature} = switch opMode {
              case ExtrudeNew:
                final fixedDist = switch extent {
                  case FixedExtent(d): d;
                  case ThroughAllExtent:
                    throw ParametricError('extrude "$extLabel": through_all requires a cut/pocket target solid');
                };
                final dir = resolveVector(data.direction, 'extrude "$extLabel" direction');
                final solid = cadDoc.add(ExtrudeFeature.along(src, fixedDist, dir, data.reversed, data.symmetric,
                  draftRad));
                {
                  editable: solid, output: solid
                };
              case ExtrudePad, ExtrudePocket:
                final sketch = src as? ConstrainedSketchFeature
                  ?? throw ParametricError("Choose a sketch on a solid face");
                final target = data.target != null
                  ? bodySolid(data.target, 'extrude "$extLabel" target')
                  : spendSolid(sketch.support ?? throw ParametricError("Pad and pocket require a face sketch"));
                if (node.field("direction") != null || data.reversed || data.symmetric)
                  throw ParametricError("Pad and pocket use the supporting face normal");
                if (opMode == ExtrudePad) {
                  final fixedDist = switch extent {
                    case FixedExtent(d): d;
                    case ThroughAllExtent:
                      throw ParametricError('extrude "$extLabel": through_all is not valid for pad');
                  };
                  final tool = cadDoc.add(ExtrudeFeature.along(src, fixedDist, sketch.workplane().normal));
                  final joined = cadDoc.add(BooleanFeature(target, tool, BooleanOperation.Fuse));
                  {
                    editable: tool, output: joined
                  };
                } else {
                  final cut = switch extent {
                    case FixedExtent(d): cadDoc.add(PocketFeature.blind(target, sketch, d));
                    case ThroughAllExtent: cadDoc.add(PocketFeature.throughAll(target, sketch));
                  };
                  {
                    editable: cut, output: cut
                  };
                }
              case ExtrudeCut, ExtrudeFuse, ExtrudeCommon:
                final target = bodySolid(data.target, 'extrude "$extLabel"');
                final dir = resolveVector(data.direction, 'extrude "$extLabel" direction');
                final tool = switch extent {
                  case FixedExtent(d):
                    cadDoc.add(ExtrudeFeature.along(src, d, dir, data.reversed, data.symmetric, draftRad));
                  case ThroughAllExtent:
                    cadDoc.add(ExtrudeFeature.throughAll(src, target, dir, data.reversed, data.symmetric, draftRad));
                };
                tool.label = extLabel + ".tool";
                if (bodyName != null) tool.group = bodyName;
                final boolOp = switch opMode {
                  case ExtrudeCut: BooleanOperation.Cut;
                  case ExtrudeFuse: BooleanOperation.Fuse;
                  default: BooleanOperation.Common;
                };
                final combined = cadDoc.add(BooleanFeature(target, tool, boolOp));
                {
                  editable: tool, output: combined
                };
            };
            {
              header: data.header, outputFeature: extrusion.output, editableFeature: extrusion.editable,
              isActive: data.active, isSolid: true
            };
          case "revolve":
            final data = revolves.get(path);
            if (data == null) throw ParametricError('Missing bound revolve at $path');
            final src = profileInput(data.source, 'revolve "${labelOf(data.header)}" source');
            final datum = data.datum_axis == null ? null
              : datumAxisByRef(data.datum_axis, 'revolve "${labelOf(data.header)}" datum_axis');
            final axis = datum != null ? datum.direction
              : resolveVector(data.axis, 'revolve "${labelOf(data.header)}" axis');
            final ox = datum != null ? datum.origin.x : data.origin_x.value / mmPerUnit;
            final oy = datum != null ? datum.origin.y : data.origin_y.value / mmPerUnit;
            final oz = datum != null ? datum.origin.z : data.origin_z.value / mmPerUnit;
            final feat = cadDoc.add(RevolveFeature(src, Vector(ox, oy, oz), axis, data.angle.value));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "hole":
            final data = holes.get(path);
            if (data == null) throw ParametricError('Missing bound hole at $path');
            final label = labelOf(data.header);
            final target = bodySolid(data.target.path, 'hole "$label"');
            final faceAxis = resolveVector(data.face_axis, 'hole "$label" face_axis');
            final xDir = DocumentHxon.holeXDirection(faceAxis);
            final faceSel = HxonFaceSupport.recipe(faceAxis, data.face_name, data.face_position,
              node.field("face_position") != null);
            final boreDia = data.diameter.value / mmPerUnit;
            final rawDepth = data.depth.value / mmPerUnit;
            final resolvedDepth = switch PartFeatureSemantics.resolveHoleThroughAll(data.mode,
              node.field("mode") != null, data.through_all, node.field("through_all") != null,
              node.field("depth") != null, rawDepth) {
                case Ok(v): v;
                case Err(reason): throw ParametricError('hole "$label": $reason');
              };
            final effMode = resolvedDepth.throughAll ? "through-all" : "blind";
            final boreDepth = resolvedDepth.depth;
            final availableDepth = resolvedDepth.throughAll ? Math.POSITIVE_INFINITY : boreDepth;
            final cbRadOpt:Null<Float> = data.counterbore_radius == null
              ? null
              : data.counterbore_radius.value / mmPerUnit;
            final cbDiaOpt:Null<Float> = data.counterbore_diameter == null
              ? null
              : data.counterbore_diameter.value / mmPerUnit;
            final cbDepOpt:Null<Float> = data.counterbore_depth == null
              ? null
              : data.counterbore_depth.value / mmPerUnit;
            final csRadOpt:Null<Float> = data.countersink_radius == null
              ? null
              : data.countersink_radius.value / mmPerUnit;
            final csDiaOpt:Null<Float> = data.countersink_diameter == null
              ? null
              : data.countersink_diameter.value / mmPerUnit;
            final csAngOpt:Null<Float> = data.countersink_angle == null
              ? null
              : data.countersink_angle.value * (180.0 / Math.PI);
            final legacyRecessDia:Null<Float> = (data.style == "counterbore" || data.style == "countersink"
              || node.field("recess_diameter") != null)
              ? data.recess_diameter.value / mmPerUnit
              : null;
            final legacyRecessDep:Null<Float> = (data.style == "counterbore"
              || node.field("recess_depth") != null)
              ? data.recess_depth.value / mmPerUnit
              : null;
            final legacyIncAngleDeg:Null<Float> = (data.style == "countersink"
              || node.field("included_angle") != null)
              ? data.included_angle.value * (180.0 / Math.PI)
              : null;
            final resolvedRecess = switch PartFeatureSemantics.resolveHoleRecess(boreDia * 0.5, availableDepth, {
              style: data.style,
              recessDiameter: legacyRecessDia,
              recessDepth: legacyRecessDep,
              includedAngleDeg: legacyIncAngleDeg,
              cboreRadius: cbRadOpt,
              cboreDiameter: cbDiaOpt,
              cboreDepth: cbDepOpt,
              csinkRadius: csRadOpt,
              csinkDiameter: csDiaOpt,
              csinkAngleDeg: csAngOpt
            }) {
              case Ok(r): r;
              case Err(reason): throw ParametricError('hole "$label": $reason');
            };
            final bcdOpt:Null<Float> = data.bolt_circle_diameter == null
              ? null
              : data.bolt_circle_diameter.value / mmPerUnit;
            final bcrOpt:Null<Float> = data.bolt_circle_radius == null
              ? null
              : data.bolt_circle_radius.value / mmPerUnit;
            final countOpt:Null<Float> = data.count == null ? null : (data.count:Float);
            final boltCircle = switch PartFeatureSemantics.resolveBoltCircle(bcdOpt, bcrOpt, countOpt,
              data.start_angle.value * (180.0 / Math.PI), data.span_angle.value * (180.0 / Math.PI)) {
                case Ok(v): v;
                case Err(reason): throw ParametricError('hole "$label": $reason');
              };
            var holeStyle = data.style;
            var holeRecessDia = data.recess_diameter.value / mmPerUnit;
            var holeRecessDep = data.recess_depth.value / mmPerUnit;
            var holeIncAngleRad = data.included_angle.value;
            switch resolvedRecess {
              case HolePlain:
              case HoleCounterbore(rr, rd):
                holeStyle = "counterbore";
                holeRecessDia = rr * 2.0;
                holeRecessDep = rd;
              case HoleCountersink(sr, angDeg, _):
                holeStyle = "countersink";
                holeRecessDia = sr * 2.0;
                holeIncAngleRad = angDeg * (Math.PI / 180.0);
            }
            final centerX = data.x.value / mmPerUnit;
            final centerY = data.y.value / mmPerUnit;
            function addHoleTool(cx:Float, cy:Float, toolLabel:String):HoleFeature {
              final tool = cadDoc.add(HoleFeature(target,
                {
                  selection: faceSel,
                  xDirection: xDir,
                  x: cx,
                  y: cy,
                  offset: 0.0,
                  flipped: false
                },
                holeStyle,
                effMode,
                boreDia,
                {
                  depth: boreDepth,
                  recessDiameter: holeRecessDia,
                  recessDepth: holeRecessDep,
                  includedAngle: holeIncAngleRad
                }));
              tool.label = toolLabel;
              if (bodyName != null) tool.group = bodyName;
              return tool;
            }
            if (boltCircle == null) {
              final holeTool = addHoleTool(centerX, centerY, label + (data.cut ? ".tool" : ""));
              final outFeat:Feature = data.cut
                ? cadDoc.add(BooleanFeature(target, holeTool, BooleanOperation.Cut))
                : holeTool;
              {
                header: data.header, outputFeature: outFeat, editableFeature: holeTool, isActive: data.active,
                isSolid: true
              };
            } else {
              final centers = PartFeatureSemantics.boltCircleHoleCenters(centerX, centerY, boltCircle);
              var combinedTool:Null<Feature> = null;
              for (idx in 0...centers.length) {
                final c = centers[idx];
                final tool = addHoleTool(c.x, c.y, '$label.bc$idx');
                // Without its own name a bore is named by feature number, which an earlier feature shifts.
                final holeId = data.header.id;
                if (holeId != null) cadDoc.nameFeature(tool, 'hxon-$holeId-bc$idx');
                combinedTool = combinedTool == null
                  ? tool
                  : cadDoc.add(BooleanFeature(combinedTool, tool, BooleanOperation.Fuse));
              }
              final finalTool = combinedTool ?? throw ParametricError('hole "$label" bolt circle produced no holes');
              final outFeat:Feature = data.cut
                ? cadDoc.add(BooleanFeature(target, finalTool, BooleanOperation.Cut))
                : finalTool;
              {
                header: data.header, outputFeature: outFeat, editableFeature: outFeat, isActive: data.active,
                isSolid: true
              };
            }
          case "fillet":
            final data = fillets.get(path);
            if (data == null) throw ParametricError('Missing bound fillet at $path');
            final src = bodySolid(data.source, 'fillet "${labelOf(data.header)}"');
            final radiusVal = switch PartFeatureSemantics.validateFinishAmount("fillet",
              data.radius.value / mmPerUnit) {
                case Ok(v): v;
                case Err(reason): throw ParametricError('fillet "${labelOf(data.header)}" $reason');
              };
            final sel = filletSelection(data);
            final feat = cadDoc.add(FilletFeature(src, radiusVal, null, null, sel));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "chamfer":
            final data = chamfers.get(path);
            if (data == null) throw ParametricError('Missing bound chamfer at $path');
            final src = bodySolid(data.source, 'chamfer "${labelOf(data.header)}"');
            final distVal = switch PartFeatureSemantics.validateFinishAmount("chamfer",
              data.distance.value / mmPerUnit) {
                case Ok(v): v;
                case Err(reason): throw ParametricError('chamfer "${labelOf(data.header)}" $reason');
              };
            final sel = chamferSelection(data);
            final feat = cadDoc.add(ChamferFeature(src, distVal, null, null, sel));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "linearPattern":
            final data = lines.get(path) ?? throw ParametricError('Missing linear pattern at $path');
            final source = bodySolid(data.source, path);
            final countVal = switch PartFeatureSemantics.validatePatternCount(data.count, 2) {
              case Ok(v): v;
              case Err(reason): throw ParametricError(reason);
            };
            final feat = cadDoc.add(LinearPatternFeature(source, countVal, data.spacing.value / mmPerUnit,
              resolveVector(data.direction, "pattern direction")));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "circularPattern":
            final data = circles.get(path) ?? throw ParametricError('Missing circular pattern at $path');
            final source = bodySolid(data.source, path);
            final countVal = switch PartFeatureSemantics.validatePatternCount(data.count, 2) {
              case Ok(v): v;
              case Err(reason): throw ParametricError(reason);
            };
            final spanRad = switch PartFeatureSemantics.validateCircularPatternSpanRad(data.span.value) {
              case Ok(v): v;
              case Err(reason): throw ParametricError(reason);
            };
            final patRadius = switch PartFeatureSemantics.validateCircularPatternRadius(data.radius.value / mmPerUnit) {
              case Ok(v): v;
              case Err(reason): throw ParametricError(reason);
            };
            final datum = data.datum_axis == null ? null : datumAxisByRef(data.datum_axis, "pattern datum_axis");
            final axis = datum != null ? datum.direction : resolveVector(data.axis, "pattern axis");
            final origin = datum != null ? datum.origin : Vector();
            final radial = if (data.radial != null) {
              resolveVector(data.radial, "pattern radial direction");
            } else {
              final d = PartFeatureSemantics.defaultPatternRadial(axis.x, axis.y, axis.z);
              Vector(d.x, d.y, d.z);
            };
            final feat = cadDoc.add(PolarPatternFeature(source, countVal, patRadius, spanRad, {
              origin: origin,
              direction: axis,
              radialDirection: radial,
              orientInstances: data.orient,
              startAngle: data.start.value
            }));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "sweep":
            final data = sweeps.get(path) ?? throw ParametricError('Missing sweep at $path');
            final profile = profileInput(data.profile, path);
            final edge = data.edge_name == null ? null : HxonEdgeSelector.recipe(data.edge_name,
              data.edge_geometry ?? "any");
            if (edge == null && data.edge_geometry != null) throw ParametricError("Choose a named path edge");
            final spine = edge == null ? profileInput(data.path, path, true) : solidInput(data.path, path);
            if (profile == spine) throw ParametricError("Choose a different path and profile");
            final feat = cadDoc.add(SweepFeature(profile, spine, edge));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "loft":
            final data = lofts.get(path) ?? throw ParametricError('Missing loft at $path');
            final sections:Array<Feature> = [];
            for (key in data.sections) {
              final section = profileInput(key, path);
              if (sections.contains(section)) throw ParametricError("Each loft section must be distinct");
              sections.push(section);
            }
            final feat = cadDoc.add(LoftFeature(sections, data.ruled));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "helix":
            final data = helices.get(path) ?? throw ParametricError('Missing helix at $path');
            final label = labelOf(data.header);
            final datum = data.datum_axis == null ? null
              : datumAxisByRef(data.datum_axis, 'helix "$label" datum_axis');
            final axis = datum != null ? datum.direction : resolveVector(data.axis, 'helix "$label" axis');
            final origin = datum != null ? datum.origin : Vector(data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit, data.origin_z.value / mmPerUnit);
            final xAxis = data.x_axis == null ? null : resolveVector(data.x_axis, 'helix "$label" x_axis');
            final endRadiusOpt:Null<Float> = data.end_radius == null ? null : data.end_radius.value / mmPerUnit;
            final pitchOpt:Null<Float> = data.pitch == null ? null : data.pitch.value / mmPerUnit;
            final heightOpt:Null<Float> = data.height == null ? null : data.height.value / mmPerUnit;
            final wireRadOpt:Null<Float> = data.wire_radius == null ? null : data.wire_radius.value / mmPerUnit;
            final wireDiaOpt:Null<Float> = data.wire_diameter == null ? null : data.wire_diameter.value / mmPerUnit;
            final spec = switch PartFeatureSemantics.resolveHelixSpec({
              radius: data.radius.value / mmPerUnit,
              endRadius: endRadiusOpt,
              pitch: pitchOpt,
              height: heightOpt,
              turns: data.turns,
              hasProfile: data.profile != null,
              wireRadius: wireRadOpt,
              wireDiameter: wireDiaOpt,
              startAngleDeg: data.start_angle.value * (180.0 / Math.PI),
              explicitLeftHanded: data.left_handed,
              segmentsPerTurn: data.segments_per_turn,
              operation: data.operation,
              hasTarget: data.target != null,
              allowOpAliases: false
            }) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('helix "$label": $reason');
            };
            final profFeat:Null<Feature> = switch spec.section {
              case ProfileSection:
                final profKey = data.profile ?? throw ParametricError('helix "$label" missing profile');
                profileInput(profKey, 'helix "$label" profile');
              case WireSection(_):
                null;
            };
            final wireRad:Null<Float> = switch spec.section {
              case ProfileSection: null;
              case WireSection(r): r;
            };
            final helixTool = cadDoc.add(HelixFeature({
              radius: spec.dims.radius,
              endRadius: spec.dims.endRadius,
              pitch: spec.dims.pitch,
              height: spec.dims.height,
              turns: spec.dims.turns,
              wireRadius: wireRad,
              profile: profFeat,
              origin: origin,
              axis: axis,
              xAxis: xAxis,
              startAngleDeg: spec.startAngleDeg,
              leftHanded: spec.leftHanded,
              segmentsPerTurn: spec.segmentsPerTurn
            }));
            final outFeat:Feature = switch spec.operation {
              case NewSolid:
                helixTool;
              case Combine(boolOp):
                final targetKey = data.target
                  ?? throw ParametricError('helix "$label" operation "${data.operation}" requires target');
                final targetFeat = bodySolid(targetKey, 'helix "$label"');
                helixTool.label = label + ".tool";
                if (bodyName != null) helixTool.group = bodyName;
                cadDoc.add(BooleanFeature(targetFeat, helixTool, toBooleanOperation(boolOp)));
            };
            {
              header: data.header, outputFeature: outFeat, editableFeature: helixTool, isActive: data.active,
              isSolid: true
            };
          case "rib":
            final data = ribs.get(path) ?? throw ParametricError('Missing rib at $path');
            final label = labelOf(data.header);
            if (PartFeatureSemantics.validateRibSectionRefs(data.path != null, data.profile != null,
              data.source != null) is Err(reason)) {
              throw ParametricError('rib "$label": $reason');
            }
            final section:Feature = if (data.path != null) {
              final p = profileInput(data.path, 'rib "$label" path', true);
              if (!(p is ConstrainedSketchFeature && p.openPath))
                throw ParametricError('rib "$label" path requires an open_path constrained sketch');
              p;
            } else if (data.profile != null) {
              profileInput(data.profile, 'rib "$label" profile', false);
            } else {
              final srcKey = data.source ?? throw ParametricError('rib "$label" requires path, profile, or source');
              profileInput(srcKey, 'rib "$label" source', true);
            };
            final isOpenWeb = section is ConstrainedSketchFeature && section.openPath;
            final depth:Null<Float> = data.depth == null ? null : data.depth.value / mmPerUnit;
            final ribTool = cadDoc.add(RibFeature(section, isOpenWeb, data.thickness.value / mmPerUnit, depth,
              data.draft.value * (180.0 / Math.PI), data.side, data.reversed));
            // Without a target or a body of its own to join, a rib is a separate solid.
            final outFeat:Feature = if (data.target != null || namedBody != null) {
              final targetFeat = bodySolid(data.target, 'rib "$label"');
              ribTool.label = label + ".tool";
              if (bodyName != null) ribTool.group = bodyName;
              cadDoc.add(BooleanFeature(targetFeat, ribTool, BooleanOperation.Fuse));
            } else {
              ribTool;
            };
            {
              header: data.header, outputFeature: outFeat, editableFeature: ribTool, isActive: data.active,
              isSolid: true
            };
          case "thread":
            final data = threads.get(path) ?? throw ParametricError('Missing thread at $path');
            final label = labelOf(data.header);
            final targetFeat = bodySolid(data.target.path, 'thread "$label"');
            final datum = data.datum_axis == null ? null
              : datumAxisByRef(data.datum_axis, 'thread "$label" datum_axis');
            final axis = datum != null ? datum.direction : resolveVector(data.axis, 'thread "$label" axis');
            final origin = datum != null ? datum.origin : Vector(data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit, data.origin_z.value / mmPerUnit);
            final xAxis = data.x_axis == null ? null : resolveVector(data.x_axis, 'thread "$label" x_axis');
            final majorOpt:Null<Float> = data.major_diameter == null
              ? null
              : data.major_diameter.value / mmPerUnit;
            final diaOpt:Null<Float> = data.diameter == null ? null : data.diameter.value / mmPerUnit;
            final nomOpt:Null<Float> = data.nominal_diameter == null
              ? null
              : data.nominal_diameter.value / mmPerUnit;
            final minorOpt:Null<Float> = data.minor_diameter == null
              ? null
              : data.minor_diameter.value / mmPerUnit;
            final sideIsInternal = switch data.side.trim().toLowerCase() {
              case "external": false;
              case "internal": true;
              case other: throw ParametricError('thread "$label": unknown side "$other" (expected external or internal)');
            };
            final isInternal = data.is_internal ?? sideIsInternal;
            if (data.is_internal != null && node.field("side") != null && isInternal != sideIsInternal) {
              throw ParametricError('thread "$label": conflicting side="${data.side}" and is_internal=$isInternal');
            }
            final spec = switch PartFeatureSemantics.resolveThreadSpec({
              majorDiameter: majorOpt,
              diameter: diaOpt,
              nominalDiameter: nomOpt,
              minorDiameter: minorOpt,
              pitch: data.pitch.value / mmPerUnit,
              length: data.length.value / mmPerUnit,
              internal: isInternal,
              explicitLeftHanded: data.left_handed,
              cosmetic: data.cosmetic,
              startAngleDeg: data.start_angle.value * (180.0 / Math.PI),
              segmentsPerTurn: data.segments_per_turn,
              starts: data.starts,
              leadInChamfer: data.lead_in_chamfer.value / mmPerUnit
            }) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('thread "$label": $reason');
            };
            if (spec.cosmetic) {
              final feat = cadDoc.add(ThreadFeature(spec, origin, axis, xAxis, targetFeat));
              {
                header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
              };
            } else {
              final threadTool = cadDoc.add(ThreadFeature(spec, origin, axis, xAxis));
              threadTool.label = label + ".tool";
              if (bodyName != null) threadTool.group = bodyName;
              final outFeat = cadDoc.add(BooleanFeature(targetFeat, threadTool, BooleanOperation.Cut));
              {
                header: data.header, outputFeature: outFeat, editableFeature: threadTool, isActive: data.active,
                isSolid: true
              };
            }
          case "shell":
            final data = shells.get(path) ?? throw ParametricError('Missing shell at $path');
            final source = bodySolid(data.source, path);
            final rawThick = data.thickness.value / mmPerUnit;
            final hasOpenFaces = data.open_faces != null && data.open_faces.length > 0;
            final selection = shellSelection(data);
            final shellThick = switch PartFeatureSemantics.resolveShellThickness(rawThick, data.outward, hasOpenFaces) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('shell "${labelOf(data.header)}": $reason');
            };
            final feat = cadDoc.add(ShellFeature(source, shellThick.signedThickness, selection));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "draft":
            final data = drafts.get(path) ?? throw ParametricError('Missing draft at $path');
            final source = bodySolid(data.source, path);
            final angleRad = switch PartFeatureSemantics.validateDraftAngleRad(data.angle.value, true) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('draft "${labelOf(data.header)}": $reason');
            };
            final selection = HxonFaceSupport.recipe(resolveVector(data.face_axis, "wall normal"), data.face_name,
              "all",
              false);
            final feat = cadDoc.add(DraftFeature(source, selection, resolveVector(data.pull, "pull direction"),
              data.offset.value / mmPerUnit, angleRad));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "mirror":
            final data = mirrors.get(path) ?? throw ParametricError('Missing mirror at $path');
            final source = bodySolid(data.source, path);
            final datum = data.datum_plane == null ? null : datumPlaneByRef(data.datum_plane, "mirror datum_plane");
            final planeToken = data.plane;
            final normal = if (datum != null) {
              datum.normal;
            } else if (node.field("normal") == null && planeToken != null) {
              final preset = switch PartFeatureSemantics.parsePlanePreset(planeToken) {
                case Ok(p): p;
                case Err(reason): throw ParametricError('mirror "${labelOf(data.header)}": $reason');
              };
              final basis = PartFeatureSemantics.planePresetBasis(preset);
              preset == PlaneXZ ? Vector(0.0, 1.0, 0.0) : Vector(basis.nx, basis.ny, basis.nz);
            } else {
              resolveVector(data.normal, "mirror normal");
            };
            final origin = datum != null ? datum.origin : normal.scale(data.offset.value / mmPerUnit);
            final keepOriginal = switch PartFeatureSemantics.resolveMirrorKeepOriginal(data.mode, data.merge) {
              case Ok(k): k;
              case Err(reason): throw ParametricError('mirror "${labelOf(data.header)}": $reason');
            };
            final modeToken = keepOriginal ? "both" : "copy";
            final feat = cadDoc.add(MirrorFeature(source, origin, normal, modeToken));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "split":
            final data = splits.get(path) ?? throw ParametricError('Missing split at $path');
            final splitLabel = labelOf(data.header);
            // A suppressed split leaves one body, whatever it would keep.
            final keepsBoth = PartFeatureSemantics.splitKeepsBoth(data.keep);
            if (!keepsBoth && data.secondary_body != null)
              throw ParametricError('split "$splitLabel": secondary_body requires keep = "both"');
            final target = bodySolid(data.target, 'split "$splitLabel"', keepsBoth);
            final datum = data.plane == null ? null : datumPlaneByRef(data.plane, 'split "$splitLabel" plane');
            final hasExplicitOrigin = data.origin != null;
            final origArr = data.origin;
            if (origArr != null && origArr.length != 3) {
              throw ParametricError('split "$splitLabel" origin requires 3 components');
            }
            final rawOx = origArr != null ? origArr[0] / mmPerUnit : 0.0;
            final rawOy = origArr != null ? origArr[1] / mmPerUnit : 0.0;
            final rawOz = origArr != null ? origArr[2] / mmPerUnit : 0.0;
            final hasExplicitNormal = node.field("normal") != null;
            final rawNorm = data.normal;
            if (rawNorm.length != 3) throw ParametricError('split "$splitLabel" normal requires 3 components');
            final resolved = switch PartFeatureSemantics.resolveSplitPlane({
              datum: datum != null ? {
                ox: datum.origin.x,
                oy: datum.origin.y,
                oz: datum.origin.z,
                nx: datum.normal.x,
                ny: datum.normal.y,
                nz: datum.normal.z
              } : null,
              hasExplicitOrigin: hasExplicitOrigin,
              rawOx: rawOx,
              rawOy: rawOy,
              rawOz: rawOz,
              hasExplicitNormal: hasExplicitNormal,
              rawNx: rawNorm[0],
              rawNy: rawNorm[1],
              rawNz: rawNorm[2],
              offset: data.offset.value / mmPerUnit,
              rawKeep: keepsBoth ? "positive" : data.keep
            }) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('split "$splitLabel": $reason');
            };
            final feat = cadDoc.add(SplitFeature(target, Vector(resolved.ox, resolved.oy, resolved.oz),
              Vector(resolved.nx, resolved.ny, resolved.nz), resolved.keepNegative));
            final targetKey = takenKey;
            if (keepsBoth && data.active && targetKey != null) {
              final secondary = data.secondary_body == null
                ? null : switch PartBodyTable.parseName(data.secondary_body) {
                  case Ok(name): name;
                  case Err(reason): throw ParametricError('split "$splitLabel": $reason');
                };
              final names = switch bodyTable.splitNames(scope, targetKey, secondary) {
                case Ok(found): found;
                case Err(reason): throw ParametricError('split "$splitLabel": $reason');
              };
              final negative = cadDoc.add(SplitFeature(target, Vector(resolved.ox, resolved.oy, resolved.oz),
                Vector(resolved.nx, resolved.ny, resolved.nz), true));
              negative.label = '$splitLabel (${names.secondary})';
              splitHalf = {feature: negative, names: names};
            }
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "boolean":
            final data = booleans.get(path);
            if (data == null) throw ParametricError('Missing bound boolean at $path');
            final first = compileByRef(data.first, 'boolean "${labelOf(data.header)}" first');
            final second = compileByRef(data.second, 'boolean "${labelOf(data.header)}" second');
            final op = switch PartFeatureSemantics.parseBooleanOp(data.operation, false) {
              case Ok(parsed): toBooleanOperation(parsed);
              case Err(reason): throw ParametricError('boolean "${labelOf(data.header)}": $reason');
            };
            _ = spendSolid(first);
            _ = spendSolid(second);
            final feat = cadDoc.add(BooleanFeature(first, second, op));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "combine":
            final data = combines.get(path) ?? throw ParametricError('Missing combine at $path');
            final owner = 'combine "${labelOf(data.header)}"';
            final op = switch PartFeatureSemantics.parseBooleanOp(data.operation, true) {
              case Ok(parsed): toBooleanOperation(parsed);
              case Err(reason): throw ParametricError('$owner: $reason');
            };
            final toolNames = switch PartFeatureSemantics.resolveCombineTools(data.target, data.tools) {
              case Ok(names): names;
              case Err(reason): throw ParametricError('$owner: $reason');
            };
            var result = spendSolid(bodyHead(data.target.trim(), owner));
            for (i in 0...toolNames.length) {
              final tool = bodyHead(toolNames[i], owner);
              if (!data.keep_tools) _ = spendSolid(tool);
              final step = cadDoc.add(BooleanFeature(result, tool, op));
              final combineId = data.header.id;
              if (i + 1 < toolNames.length) {
                step.label = '${labelOf(data.header)}.step$i';
                if (combineId != null) cadDoc.nameFeature(step, 'hxon-${combineId}__step$i');
              }
              result = step;
            }
            {
              header: data.header, outputFeature: result, editableFeature: result, isActive: data.active, isSolid: true
            };
          default:
            final ext = extensionByKind.get(node.kind);
            if (ext != null) {
              final compiled = ext.compileBlock(node.kind, path, node, part, cadDoc, mmPerUnit, compileByRef);
              final base = compiled == null ? null : baseSolid(compiled.outputFeature, extensions);
              if (base != null) _ = spendSolid(base);
              compiled;
            } else if (node.kind == "sheetBase" || node.kind == "sheetFlange" || node.kind == "sheetCut"
              || node.kind == "sheetHem" || node.kind == "sheetJog" || node.kind == "sheetRip"
              || node.kind == "sheetCorner") {
              throw ParametricError('Extension block "${node.kind}" requires a registered PartHxonExtension (use SheetHxon.parse or pass SheetHxon.extensions())');
            } else {
              null;
            }
        };

        building = previous;
        visiting.remove(rec.path);
        final ownScope = scope;
        final inputKey = takenKey;
        final spent = spentKeys;
        final half = splitHalf;
        scope = outer.scope;
        takenKey = outer.takenKey;
        spentKeys = outer.spentKeys;
        splitHalf = outer.splitHalf;
        if (built == null) return;
        final header = built.header;
        final outputFeature = built.outputFeature;
        final editableFeature = built.editableFeature;
        final isActive = built.isActive;
        final isSolid = built.isSolid;
        final label = labelOf(header);
        // Use the authored ID even when dependency order or the display label changes.
        final stableId = header.id;
        if (stableId != null) {
          cadDoc.nameFeature(outputFeature, "hxon-" + stableId);
          if (editableFeature != outputFeature) cadDoc.nameFeature(editableFeature, "hxon-" + stableId + "-tool");
          if (half != null) cadDoc.nameFeature(half.feature, "hxon-" + stableId + "__negative");
        }
        outputFeature.label = label;
        if (bodyName != null) outputFeature.group = bodyName;
        if (!isActive) {
          // Hydrating a snapshot has no live edit transaction or undo entry.
          editableFeature.restoreActive(false);
          if (outputFeature != editableFeature) outputFeature.restoreActive(false);
        }

        final entry:FeatureEntry = {
          kind: node.kind,
          path: path,
          blockId: header.id,
          label: label,
          outputFeature: outputFeature,
          editableFeature: editableFeature,
          solid: isSolid,
          bodyName: bodyName,
          negativeHalf: half?.feature
        };
        entriesByPath.set(path, entry);
        final id = header.id;
        if (id != null) {
          entriesByBlockId.set(id, entry);
          featureLookup.set(id, outputFeature);
        }
        if (isSolid) {
          compiledSolids.set(path, true);
          lastSolidFeature = outputFeature;
          addSolid(path, outputFeature);
          for (key in spent) bodyTable.spend(key);
          if (half != null) {
            final negativeKey = path + "__negative";
            addSolid(negativeKey, half.feature);
            bodyTable.commitSplit(path, negativeKey, half.names);
          } else {
            bodyTable.commit(path, ownScope, inputKey);
            final name = bodyTable.ownerOf(path);
            // Sheet metal names its stock in `material`.
            final hasMaterial = node.field("material") != null && node.kind != "sheetBase";
            if (name != null && inputKey == null && !declaredBodies.exists(name)
              && (hasMaterial || node.field("export") != null)) {
              final read = PartBodyTable.readMetadata(node, nodeKey, binding.model);
              bodyTable.describe(name, PartBodyMetadata(hasMaterial ? read.material : null, read.export));
            }
          }
        }
      };

      if (producer == null) {
        for (rec in nodesInOrder) compileRecord(rec);
      }
      else {
        cadDoc.setOutput(visibleOutput(compileByRef(producer, "reference repair"), extensions));
      }

      if (producer == null) {
        final inconsistent = bodyTable.problem();
        if (inconsistent != null) throw ParametricError(inconsistent);
        for (head in bodyTable.finish()) {
          final solid = solidByKey.get(head.featureId);
          if (solid != null) {
            bodyOutputs.push({
              name: head.name,
              output: visibleOutput(solid, extensions),
              metadata: head.metadata
            });
          }
        }
        final shown = Map<String, Bool>();
        for (bodyInfo in bodyNodes) {
          final bodyData = bodyInfo.body;
          if (!bodyData.active) continue;
          final bodyLabel = PartBodyTable.labelOf(bodyInfo.block);
          var lastBodySolid:Null<Feature> = null;
          for (featPath in bodyInfo.featurePaths) {
            if (compiledSolids.exists(featPath)) {
              final entry = entriesByPath.get(featPath);
              if (entry != null) lastBodySolid = entry.outputFeature;
            }
          }
          final bodyOutName = bodyData.output;
          final bodyOut = bodyOutName != null
            ? resolveFeature(featureLookup, bodyOutName, 'body "$bodyLabel" output')
            : (bodyOutputs.find(item -> item.name == bodyLabel)?.output ?? lastBodySolid);
          if (bodyOut != null) {
            shown.set(bodyLabel, true);
            final element = cadDoc.createElement(bodyLabel, visibleOutput(bodyOut, extensions));
            final bodyId = bodyData.header.id;
            if (bodyId != null) elementsByBodyId.set(bodyId, element);
          }
        }
        if (bodyOutputs.length > 1) {
          for (body in bodyOutputs) {
            if (!shown.exists(body.name)) _ = cadDoc.createElement(body.name, body.output);
          }
        }
      }

      final explicitOutput = part.output;
      if (producer == null && explicitOutput != null) {
        cadDoc.setOutput(visibleOutput(resolveFeature(featureLookup, explicitOutput,
          'part "${labelOf(part.header)}" output'), extensions));
      } else if (producer == null && lastSolidFeature != null) {
        final exported = [for (body in bodyOutputs) if (body.metadata.export) body];
        if (exported.length == 0) throw ParametricError("The part exports none of its bodies");
        cadDoc.setOutput(if (exported.length > 1) {
          cadDoc.add(ToolCollectionFeature([for (body in exported) body.output], [for (body in exported) body.name]));
        } else if (bodyOutputs.length > 1) {
          exported[0].output;
        } else {
          visibleOutput(lastSolidFeature, extensions);
        });
      }

      cadDoc.recompute();
      checkSolidOperations(entriesByPath, id -> building = id);
      building = null;
      for (sketch in projectedSketches) {
        for (edge in sketch.externals()) {
          if (edge.state == "dangling") {
            for (entry in entriesByPath) {
              if (entry.outputFeature == sketch) building = entry.blockId ?? entry.path;
            }
            throw ParametricError('projectEdge #${edge.id}: ${edge.message}');
          }
        }
      }
      return Ok({
        document: cadDoc,
        hasProjections: projectedSketches.length > 0,
        mmPerUnit: mmPerUnit,
        entriesByPath: entriesByPath,
        entriesByBlockId: entriesByBlockId,
        elementsByBodyId: elementsByBodyId,
        bodies: bodyOutputs,
        datumPlanes: datumPlanes,
        datumAxes: datumAxes
      });
    } catch (error:Exception) {
      if (error is RecomputeError) {
        final failed = error.feature.toInt();
        for (entry in entriesByPath) {
          if (entry.outputFeature.id.toInt() == failed || entry.editableFeature.id.toInt() == failed)
            building = entry.blockId ?? entry.path;
        }
      }
      if (!cadDoc.isClosed()) cadDoc.close();
      final owner = building;
      if (onFailure != null && owner != null) onFailure(owner);
      return Err(error.message);
    }
  }

  /** A successful kernel operation can still miss the body or create a detached solid. */
  internal static function checkSolidOperations(entries:Map<String, FeatureEntry>, ?checking:(String) -> Void):Void {
    for (entry in entries) {
      final feature = entry.outputFeature;
      if (feature.active && (entry.kind == "loft" || entry.kind == "sweep")) {
        if (checking != null) checking(entry.blockId ?? entry.path);
        final result = feature.currentShape() ?? throw ParametricError("Missing profile operation result");
        if (result.subshapeCount(CadKit.ShapeKind.Solid) != 1 || !(result.volume() > 0))
          throw ParametricError("Profiles must produce one solid");
      }
      if (feature.active && (entry.kind == "helix" || entry.kind == "rib" || entry.kind == "thread"
        || entry.kind == "split")) {
        if (checking != null) checking(entry.blockId ?? entry.path);
        final result = feature.currentShape() ?? throw ParametricError("Missing operation result");
        if (result.subshapeCount(CadKit.ShapeKind.Solid) < 1 || !(result.volume() > 0))
          throw ParametricError('${entry.kind} must produce a positive-volume solid');
      }
      final hole = entry.kind == "hole";
      if ((!hole && entry.kind != "extrude") || !feature.active) continue;
      final pocket = feature is PocketFeature;
      final cutLike = hole || pocket || (feature is BooleanFeature && feature.operation == BooleanOperation.Cut);
      final commonLike = feature is BooleanFeature && feature.operation == BooleanOperation.Common;
      final target = switch feature {
        case cut is PocketFeature: cut.target;
        case operation is BooleanFeature: operation.first;
        case _: continue;
      };
      if (checking != null) checking(entry.blockId ?? entry.path);
      final before = target.currentShape() ?? throw ParametricError("Missing supporting solid");
      final after = feature.currentShape() ?? throw ParametricError("Missing solid operation result");
      final count = after.subshapeCount(CadKit.ShapeKind.Solid);
      if (count == 0) throw ParametricError("The operation would remove the entire solid");
      if (!cutLike && !commonLike && count > before.subshapeCount(CadKit.ShapeKind.Solid))
        throw ParametricError("The pad must join the supporting solid");
      if (commonLike) {
        if (!(after.volume() > 0)) throw ParametricError("Common extrusion produced an empty solid");
        continue;
      }
      final change = after.volume() - before.volume();
      final least = FeatureGraphCheckpoints.LEAST_CHANGE * before.volume();
      if (!Math.isFinite(change) || (cutLike ? -change : change) <= least) {
        throw ParametricError(hole
          ? "Hole misses the supporting solid" : "The profile must overlap the supporting solid");
      }
    }
  }

  internal static function filletSelection(data:HxonPartFillet):Null<SelectionRecipe> {
    return buildEdgeSelection({
      geometry: data.edge_geometry,
      name: data.edge_name,
      parallel: data.edge_parallel,
      position: data.edge_position,
      axis: data.edge_axis,
      expectedCount: data.expected_count,
      edges: data.edge
    }, 'fillet "${labelOf(data.header)}"');
  }

  internal static function chamferSelection(data:HxonPartChamfer):Null<SelectionRecipe> {
    return buildEdgeSelection({
      geometry: data.edge_geometry,
      name: data.edge_name,
      parallel: data.edge_parallel,
      position: data.edge_position,
      axis: data.edge_axis,
      expectedCount: data.expected_count,
      edges: data.edge
    }, 'chamfer "${labelOf(data.header)}"');
  }

  internal static function shellSelection(data:HxonPartShell):SelectionRecipe {
    final axis = resolveVector(data.face_axis, "opening normal");
    final open = data.open_faces;
    if (data.face_name != null) return HxonFaceSupport.recipe(axis, data.face_name, "all", false);
    if (open != null && open.length > 0) return resolveShellOpenFaces(open, axis);
    return SelectionRecipe("face", "plane", axis, "max", axis, 1);
  }

  internal static function buildEdgeSelection(input:{
    ?geometry:String,
    ?name:String,
    ?parallel:Array<Float>,
    ?position:String,
    ?axis:Array<Float>,
    ?expectedCount:Int,
    ?edges:Array<cadkit.parametric.DocumentHxonSchema.HxonPartEdge>
  }, owner:String):Null<SelectionRecipe> {
    final geometry = input.geometry;
    final name = input.name;
    final parallel = input.parallel;
    final position = input.position;
    final axis = input.axis;
    final expectedCount = input.expectedCount;
    final edges = input.edges;
    if (edges != null && edges.length > 0) {
      if (name != null || geometry != null || parallel != null || position != null || axis != null
        || (expectedCount != null && expectedCount != edges.length)) {
        throw ParametricError('$owner has conflicting edge selectors or count');
      }
      return SelectionSet([for (edge in edges) {
        if (edge.header.id == null) throw ParametricError("Assign a persistent ID to each edge");
        HxonEdgeSelector.recipe(edge.edge_name, edge.edge_geometry);
      }]).recipe();
    }
    if (name != null) {
      if (parallel != null || position != null || axis != null || (expectedCount != null && expectedCount != 1))
        throw ParametricError('$owner cannot combine edge_name with an edge query');
      return HxonEdgeSelector.recipe(name, geometry ?? "any");
    }
    if (geometry == null && parallel == null && position == null && axis == null && expectedCount == null) return null;
    if (position != null) {
      if (PartFeatureSemantics.parseEdgePosition(position) is Err(reason)) {
        throw ParametricError('$owner: $reason');
      }
    }
    final par = parallel == null ? null : resolveVector(parallel, '$owner edge_parallel');
    final ax = axis == null ? null : resolveVector(axis, '$owner edge_axis');
    return SelectionRecipe("edge",
      geometry ?? "any",
      par,
      position ?? "all",
      ax,
      expectedCount ?? 1);
  }

  static function toMmOpt(q:Null<Millimetres>, mmPerUnit:Float):Null<Float>
    return q == null ? null : q.value / mmPerUnit;

  static function resolveSketchPrim(input:PartFeatureSemantics.SketchPrimitiveInput,
      owner:String):PartFeatureSemantics.ResolvedSketchPrimitive2D {
    return switch PartFeatureSemantics.resolveSketchPrimitive(input) {
      case Ok(p): p;
      case Err(reason): throw ParametricError('$owner: $reason');
    };
  }

  static function toBooleanOperation(op:cadkit.ir.PartFeatureSemantics.PartBooleanOp):BooleanOperation return switch op {
    case Fuse: BooleanOperation.Fuse;
    case Cut: BooleanOperation.Cut;
    case Common: BooleanOperation.Common;
  };

  static function resolvePlane(name:String, x:Float, y:Float, z:Float):Plane {
    final basis = switch PartFeatureSemantics.resolvePlaneBasis(name) {
      case Ok(b): b;
      case Err(reason): throw ParametricError(reason);
    };
    return Plane(Vector(x, y, z), Vector(basis.xx, basis.xy, basis.xz),
      Vector(basis.nx, basis.ny, basis.nz));
  }

  static function offsetPlane(base:Plane, x:Float, y:Float, z:Float):Plane
    return HxonPartGraph.offsetPlane(base, x, y, z);

  static function compileDatumPlane(data:cadkit.parametric.DocumentHxonSchema.HxonPartDatumPlane,
      node:Block, _path:String, mmPerUnit:Float, cadDoc:Document,
      compileRefId:(String, String) -> FeatureId,
      datumPlaneByRef:(String, String) -> Plane):Plane {
    final owner = 'datumPlane "${labelOf(data.header)}"';
    final resolved = HxonPartGraph.resolveDatumPlane(data, mmPerUnit, datumPlaneByRef, d -> {
      final axis = d.face_axis ?? throw ParametricError('$owner support requires face_axis');
      final normal = resolveVector(axis, '$owner face_axis');
      final sourceId = compileRefId(d.support ?? "", '$owner support');
      final source = cadDoc.featureById(sourceId) ?? throw ParametricError('$owner support not found');
      final recipe = HxonFaceSupport.recipe(normal, d.face_name, d.face_position,
        node.field("face_position") != null);
      cadDoc.recompute();
      cadkit.sketch.FaceWorkplane.resolve(source.currentShape()
        ?? throw ParametricError('$owner support has no solid'),
        recipe, cadkit.sketch.FaceWorkplane.xForNormal(normal), 0, false, EvaluationContext(cadDoc));
    });
    if (resolved == null) throw ParametricError('Invalid $owner configuration');
    return resolved;
  }

  static function resolveShellOpenFaces(tokens:Array<String>, axis:Vector):SelectionRecipe {
    return switch PartFeatureSemantics.resolveShellOpenFaces(tokens) {
      case Ok(AxisMax): SelectionRecipe("face", "plane", axis, "max", axis, 1);
      case Ok(AxisMin): SelectionRecipe("face", "plane", axis, "min", axis, 1);
      case Ok(AxisEnds): SelectionRecipe("face", "plane", axis, "ends", axis, 2);
      case Ok(XMax): SelectionRecipe("face", "plane", Vector.X(), "max", Vector.X(), 1);
      case Ok(XMin): SelectionRecipe("face", "plane", Vector.X(), "min", Vector.X(), 1);
      case Ok(YMax): SelectionRecipe("face", "plane", Vector.Y(), "max", Vector.Y(), 1);
      case Ok(YMin): SelectionRecipe("face", "plane", Vector.Y(), "min", Vector.Y(), 1);
      case Ok(Closed): throw ParametricError('Closed shell without removed faces is not supported by ShellFeature');
      case Err(reason): throw ParametricError(reason);
    };
  }

  internal static function resolveVector(values:Array<Float>, owner:String):Vector
    return HxonPartGraph.requireVector(values, owner);

  static function resolveFeature(map:Map<String, Feature>, key:String, owner:String):Feature {
    final found = map.get(key);
    if (found != null) return found;
    throw ParametricError('Unknown feature reference "$key" in $owner');
  }

  static function featureIndex<T>(root:Array<T>, bodies:Array<HxonPartBody>,
      children:(HxonPartBody) -> Array<T>, header:(T) -> BlockHeader):Map<String, T>
    return HxonPartGraph.featureIndex(root, bodies, children, header);

  static function headerPath(header:BlockHeader):String return HxonPartGraph.headerPath(header);

  internal static function labelOf(header:BlockHeader):String return HxonPartGraph.labelOf(header);
}
