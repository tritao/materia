package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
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
import cadkit.parametric.features.SketchFeature;
import componentkit.PartFeatureSemantics;
import spatialkit.LengthUnit;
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
  final datumPlanes:Map<String, Plane>;
  final datumAxes:Map<String, DatumAxisData>;
  final hasProjections:Bool;
}

@:allow(cadkit.parametric.DocumentHxon)
@:allow(cadkit.parametric.DocumentHxonProjection)
class DocumentHxonCompiler {
  /** The solid an operation modifies, or null for one that starts a new solid. */
  static function baseSolid(feature:Feature, ?sheetMetal:SheetMetalHxonExtension):Null<Feature> {
    if (feature is BooleanFeature) return feature.first;
    if (feature is PocketFeature) return feature.target;
    if (feature is FilletFeature) return feature.source;
    if (feature is LinearPatternFeature) return feature.source;
    if (feature is PolarPatternFeature) return feature.source;
    if (feature is ShellFeature) return feature.source;
    if (feature is DraftFeature) return feature.source;
    if (feature is MirrorFeature) return feature.source;
    if (feature is ChamferFeature) return feature.source;
    return sheetMetal?.baseSolid(feature);
  }

  static function visibleOutput(feature:Feature, ?sheetMetal:SheetMetalHxonExtension):Feature {
    var current = feature;
    while (!current.active) {
      current = baseSolid(current, sheetMetal)
        ?? throw new ParametricError("Cannot suppress the output without a base solid");
    }
    return current;
  }

  static function compile(binding:Binding<HxonPart>, ?onFailure:(String) -> Void,
      ?producer:String, ?sheetMetal:SheetMetalHxonExtension):Result<CompileOutput, String> {
    final part = binding.value;
    final metresPerUnit = try {
      LengthUnit.metresPerUnit(part.length_unit);
    } catch (error:Exception) {
      return Err('part "${labelOf(part.header)}" invalid length_unit "${part.length_unit}": ${error.message}');
    };
    final mmPerUnit = metresPerUnit * 1000.0;

    // Resolve typed bindings independently of the source order used for history.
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
    final lines = featureIndex(part.linearPattern, part.body, body -> body.linearPattern, item -> item.header);
    final circles = featureIndex(part.circularPattern, part.body, body -> body.circularPattern, item -> item.header);
    final mirrors = featureIndex(part.mirror, part.body, body -> body.mirror, item -> item.header);
    final shells = featureIndex(part.shell, part.body, body -> body.shell, item -> item.header);
    final drafts = featureIndex(part.draft, part.body, body -> body.draft, item -> item.header);
    final sweeps = featureIndex(part.sweep, part.body, body -> body.sweep, item -> item.header);
    final lofts = featureIndex(part.loft, part.body, body -> body.loft, item -> item.header);
    final helices = featureIndex(part.helix, part.body, body -> body.helix, item -> item.header);
    final ribs = featureIndex(part.rib, part.body, body -> body.rib, item -> item.header);
    final sheetBases = featureIndex(part.sheetBase, part.body, body -> body.sheetBase, item -> item.header);
    final sheetFlanges = featureIndex(part.sheetFlange, part.body, body -> body.sheetFlange, item -> item.header);
    final sheetHems = featureIndex(part.sheetHem, part.body, body -> body.sheetHem, item -> item.header);
    final sheetRips = featureIndex(part.sheetRip, part.body, body -> body.sheetRip, item -> item.header);
    final sheetCorners = featureIndex(part.sheetCorner, part.body, body -> body.sheetCorner, item -> item.header);
    final bodies = new Map<String, HxonPartBody>();
    for (body in part.body) bodies.set(headerPath(body.header), body);

    final cadDoc = new Document(null, true, part.length_unit);
    final entriesByPath = new Map<String, FeatureEntry>();
    final entriesByBlockId = new Map<String, FeatureEntry>();
    final featureLookup = new Map<String, Feature>();
    final elementsByBodyId = new Map<String, Element>();
    final datumPlanes = new Map<String, Plane>();
    final datumAxes = new Map<String, DatumAxisData>();
    final datumPathsDone = new Map<String, Bool>();
    var lastSolidFeature:Null<Feature> = null;
    final projectedSketches:Array<ConstrainedSketchFeature> = [];

    // Collect every authored feature block with its enclosing body label so we can resolve
    // feature dependencies topologically (e.g. after StructureTransaction.Move appends a block).
    final nodesInOrder:Array<{node:Block, path:String, bodyName:Null<String>}> = [];
    final nodeLookup = new Map<String, {node:Block, path:String, bodyName:Null<String>}>();
    final bodyNodes:Array<{block:Block, body:HxonPartBody, featurePaths:Array<String>}> = [];

    function registerNode(node:Block, bodyName:Null<String>):Void {
      final path = HxonPath.blockPath(node);
      final rec = {node: node, path: path, bodyName: bodyName};
      nodesInOrder.push(rec);
      final id = node.id;
      if (id != null) nodeLookup.set(id, rec);
    }

    final rootBlock = binding.document.roots[0];
    for (child in rootBlock.children) {
      if (child.kind == "param" || child.kind == "port" || child.kind == "pinnedAsset"
        || child.kind == "facet") {
        continue;
      }
      if (child.kind == "body") {
        final bodyPath = HxonPath.blockPath(child);
        final bodyData = bodies.get(bodyPath);
        if (bodyData == null) return Err('Missing bound body at $bodyPath');
        final bodyLabel = labelOf(bodyData.header);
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

    final visiting = new Map<String, Bool>();
    final compiledSolids = new Map<String, Bool>();
    var building:Null<String> = null;

    try {
      var compileRecord:({node: Block, path: String, bodyName: Null<String>}) -> Void = _ -> {};
      function compileByRef(key:String, owner:String):Feature {
        final existing = featureLookup.get(key);
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key);
        if (targetRec == null) throw new ParametricError('Unknown feature reference "$key" in $owner');
        compileRecord(targetRec);
        return resolveFeature(featureLookup, key, owner);
      }

      function profileInput(key:String, owner:String, allowPath:Bool = false):Feature {
        final source = compileByRef(key, owner);
        if (!allowPath && source is ConstrainedSketchFeature && source.openPath)
          throw new ParametricError("This operation requires a closed section");
        if (!(source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature))
          throw new ParametricError('$owner requires a sketch or profile');
        return source;
      }

      function solidInput(key:String, owner:String):Feature {
        final source = compileByRef(key, owner);
        if (source is SketchFeature || source is ConstrainedSketchFeature || source is ProfileFeature)
          throw new ParametricError('$owner requires a solid source');
        return source;
      }

      function requireSheetMetal(kind:String):SheetMetalHxonExtension
        return sheetMetal
          ?? throw new ParametricError('Sheet-metal block "$kind" requires a SheetMetalHxonExtension (use SheetHxon.parse or pass SheetHxon.extension())');

      function datumPlaneByRef(key:String, owner:String):Plane {
        final existing = datumPlanes.get(key);
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key);
        if (targetRec == null || targetRec.node.kind != "datumPlane")
          throw new ParametricError('Unknown datum plane "$key" in $owner');
        compileRecord(targetRec);
        final resolved = datumPlanes.get(key);
        if (resolved == null) throw new ParametricError('Datum plane "$key" is inactive or unresolved in $owner');
        return resolved;
      }

      function datumAxisByRef(key:String, owner:String):DatumAxisData {
        final existing = datumAxes.get(key);
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key);
        if (targetRec == null || targetRec.node.kind != "datumAxis")
          throw new ParametricError('Unknown datum axis "$key" in $owner');
        compileRecord(targetRec);
        final resolved = datumAxes.get(key);
        if (resolved == null) throw new ParametricError('Datum axis "$key" is inactive or unresolved in $owner');
        return resolved;
      }

      compileRecord = function(rec:{node:Block, path:String, bodyName:Null<String>}):Void {
        if (entriesByPath.exists(rec.path) || datumPathsDone.exists(rec.path)) return;
        if (visiting.exists(rec.path)) throw new ParametricError('Cyclic feature dependency involving ${rec.path}');
        visiting.set(rec.path, true);
        final previous = building;
        building = rec.node.id ?? rec.path;
        final node = rec.node;
        final path = rec.path;
        final bodyName = rec.bodyName;
        if (node.kind == "datumPlane") {
          final data = datumPlaneDefs.get(path);
          if (data == null) throw new ParametricError('Missing bound datumPlane at $path');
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
          if (data == null) throw new ParametricError('Missing bound datumAxis at $path');
          if (data.active) {
            final origin = new Vector(data.origin_x.value / mmPerUnit, data.origin_y.value / mmPerUnit,
              data.origin_z.value / mmPerUnit);
            final dir = resolveVector(data.direction, 'datumAxis "${labelOf(data.header)}" direction');
            final axisData:DatumAxisData = {origin: origin, direction: dir};
            final id = data.header.id;
            if (id != null) datumAxes.set(id, axisData);
            datumAxes.set(path, axisData);
          }
          datumPathsDone.set(path, true);
          building = previous;
          visiting.remove(rec.path);
          return;
        }
        final built:Null<{
          final header:BlockHeader;
          final outputFeature:Feature;
          final editableFeature:Feature;
          final isActive:Bool;
          final isSolid:Bool;
        }> = switch node.kind {
          case "sketch":
            final data = sketches.get(path);
            if (data == null) throw new ParametricError('Missing bound sketch at $path');
            final plane = data.datum_plane != null
              ? offsetPlane(datumPlaneByRef(data.datum_plane, 'sketch "$path" datum_plane'),
              data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit)
              : resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit);
            final feat = cadDoc.add(new SketchFeature(data.profile,
              data.width.value / mmPerUnit,
              data.height.value / mmPerUnit,
              plane,
              data.radius.value / mmPerUnit));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: false
            };
          case "constrained":
            final data = constrained.get(path);
            if (data == null) throw new ParametricError('Missing bound constrained sketch at $path');
            final support = data.support;
            final axis = data.face_axis;
            if (support == null && (axis != null || data.face_name != null || node.field("face_position") != null))
              throw new ParametricError("A face selector requires a sketch support");
            if (support != null && (axis == null || node.field("plane") != null || data.datum_plane != null
              || node.field("x") != null || node.field("y") != null || node.field("z") != null)) {
              throw new ParametricError("An attached sketch requires face_axis and cannot specify a fixed plane or origin");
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
              final key = p.header.id ?? throw new ParametricError("Missing persistent ID on projectEdge");
              final source = compileByRef(p.source, 'projectEdge #$key');
              final recipe = buildEdgeSelection(p.edge_geometry, p.edge_name, p.edge_parallel, p.edge_position,
                p.edge_axis, 1,
                'projectEdge #$key') ?? throw new ParametricError('Missing selector for projectEdge #$key');
              {
                key: key, source: source, recipe: recipe
              };
            }];
            if (attachment != null || projections.length > 0) cadDoc.recompute();
            final plane = attachment != null
              ? cadkit.sketch.FaceWorkplane.resolve(attachment.source.currentShape()
              ?? throw new ParametricError("Sketch support has no solid"), attachment.recipe, attachment.x, 0, false,
              new EvaluationContext(cadDoc))
              : data.datum_plane != null
              ? offsetPlane(datumPlaneByRef(data.datum_plane, 'constrained "$path" datum_plane'),
              data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit)
              : resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit);
            final feat = cadDoc.add(HxonSketch.build(data, plane, part.length_unit, projections, attachment, node));
            if (projections.length > 0) projectedSketches.push(feat);
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: false
            };
          case "profile":
            final data = profiles.get(path);
            if (data == null) throw new ParametricError('Missing bound profile at $path');
            if (data.vertex.length < 3)
              throw new ParametricError('profile "${labelOf(data.header)}" requires at least 3 vertex blocks');
            final plane = data.datum_plane != null
              ? offsetPlane(datumPlaneByRef(data.datum_plane, 'profile "$path" datum_plane'),
              data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit)
              : resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit);
            final edges:Array<ProfileEdge> = [];
            for (i in 0...data.vertex.length) {
              final cur = data.vertex[i];
              final nxt = data.vertex[(i + 1) % data.vertex.length];
              final from = new Vector(cur.u.value / mmPerUnit, cur.v.value / mmPerUnit, 0);
              final to = new Vector(nxt.u.value / mmPerUnit, nxt.v.value / mmPerUnit, 0);
              edges.push(ProfileEdge.Named(HxonPath.slug(labelOf(cur.header)),
                ProfileEdge.Straight(from, to)));
            }
            final feat = cadDoc.add(new ProfileFeature(edges, plane));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: false
            };
          case "block":
            final data = blocks.get(path);
            if (data == null) throw new ParametricError('Missing bound block at $path');
            final feat = cadDoc.add(new BlockFeature(data.x.value / mmPerUnit,
              data.y.value / mmPerUnit,
              data.z.value / mmPerUnit,
              data.align));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "cylinder":
            final data = cylinders.get(path);
            if (data == null) throw new ParametricError('Missing bound cylinder at $path');
            final datum = data.datum_axis == null ? null
              : datumAxisByRef(data.datum_axis, 'cylinder "${labelOf(data.header)}" datum_axis');
            final axis = datum != null ? datum.direction
              : resolveVector(data.axis, 'cylinder "${labelOf(data.header)}" axis');
            final origin = datum != null ? datum.origin : new Vector(data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit,
              data.origin_z.value / mmPerUnit);
            final feat = cadDoc.add(new CylinderAlongFeature(origin,
              axis,
              data.radius.value / mmPerUnit,
              data.from.value / mmPerUnit,
              data.to.value / mmPerUnit));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "extrude":
            final data = extrudes.get(path);
            if (data == null) throw new ParametricError('Missing bound extrude at $path');
            final src = profileInput(data.source, 'extrude "${labelOf(data.header)}" source');
            final amount = data.amount.value / mmPerUnit;
            final extrusion:{editable:Feature, output:Feature} = switch data.operation {
              case "new":
                final dir = resolveVector(data.direction, 'extrude "${labelOf(data.header)}" direction');
                final solid = cadDoc.add(ExtrudeFeature.along(src, amount, dir, data.reversed, data.symmetric,
                  data.draft.value));
                {
                  editable: solid, output: solid
                };
              case "pad", "pocket":
                final sketch = src as? ConstrainedSketchFeature
                  ?? throw new ParametricError("Choose a sketch on a solid face");
                final target = sketch.support ?? throw new ParametricError("Pad and pocket require a face sketch");
                if (node.field("direction") != null || data.reversed || data.symmetric)
                  throw new ParametricError("Pad and pocket use the supporting face normal");
                if (data.operation == "pad") {
                  final tool = cadDoc.add(ExtrudeFeature.along(src, amount, sketch.workplane().normal));
                  final joined = cadDoc.add(new BooleanFeature(target, tool, BooleanOperation.Fuse));
                  {
                    editable: tool, output: joined
                  };
                } else {
                  final cut = cadDoc.add(PocketFeature.blind(target, sketch, amount));
                  {
                    editable: cut, output: cut
                  };
                }
              case other: throw new ParametricError('Unknown extrusion operation "$other"');
            };
            {
              header: data.header, outputFeature: extrusion.output, editableFeature: extrusion.editable,
              isActive: data.active, isSolid: true
            };
          case "revolve":
            final data = revolves.get(path);
            if (data == null) throw new ParametricError('Missing bound revolve at $path');
            final src = profileInput(data.source, 'revolve "${labelOf(data.header)}" source');
            final datum = data.datum_axis == null ? null
              : datumAxisByRef(data.datum_axis, 'revolve "${labelOf(data.header)}" datum_axis');
            final axis = datum != null ? datum.direction
              : resolveVector(data.axis, 'revolve "${labelOf(data.header)}" axis');
            final ox = datum != null ? datum.origin.x : data.origin_x.value / mmPerUnit;
            final oy = datum != null ? datum.origin.y : data.origin_y.value / mmPerUnit;
            final oz = datum != null ? datum.origin.z : data.origin_z.value / mmPerUnit;
            final feat = cadDoc.add(new RevolveFeature(src, ox, oy, oz, axis.x, axis.y, axis.z, data.angle.value));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "hole":
            final data = holes.get(path);
            if (data == null) throw new ParametricError('Missing bound hole at $path');
            final target = compileByRef(data.target, 'hole "${labelOf(data.header)}" target');
            final faceAxis = resolveVector(data.face_axis, 'hole "${labelOf(data.header)}" face_axis');
            final xDir = DocumentHxon.holeXDirection(faceAxis);
            final faceSel = HxonFaceSupport.recipe(faceAxis, data.face_name, data.face_position,
              node.field("face_position") != null);
            final holeTool = cadDoc.add(new HoleFeature(target,
              faceSel,
              xDir,
              data.style,
              data.mode,
              data.x.value / mmPerUnit,
              data.y.value / mmPerUnit,
              data.diameter.value / mmPerUnit,
              data.depth.value / mmPerUnit,
              data.recess_diameter.value / mmPerUnit,
              data.recess_depth.value / mmPerUnit,
              0.0,
              false,
              data.included_angle.value));
            holeTool.label = labelOf(data.header) + (data.cut ? ".tool" : "");
            if (bodyName != null) holeTool.group = bodyName;
            final outFeat:Feature = data.cut
              ? cadDoc.add(new BooleanFeature(target, holeTool, BooleanOperation.Cut))
              : holeTool;
            {
              header: data.header, outputFeature: outFeat, editableFeature: holeTool, isActive: data.active,
              isSolid: true
            };
          case "fillet":
            final data = fillets.get(path);
            if (data == null) throw new ParametricError('Missing bound fillet at $path');
            final src = compileByRef(data.source, 'fillet "${labelOf(data.header)}" source');
            final sel = buildEdgeSelection(data.edge_geometry,
              data.edge_name,
              data.edge_parallel,
              data.edge_position,
              data.edge_axis,
              data.expected_count,
              'fillet "${labelOf(data.header)}"', data.edge);
            final feat = cadDoc.add(new FilletFeature(src, data.radius.value / mmPerUnit, null, null, sel));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "chamfer":
            final data = chamfers.get(path);
            if (data == null) throw new ParametricError('Missing bound chamfer at $path');
            final src = compileByRef(data.source, 'chamfer "${labelOf(data.header)}" source');
            final sel = buildEdgeSelection(data.edge_geometry,
              data.edge_name,
              data.edge_parallel,
              data.edge_position,
              data.edge_axis,
              data.expected_count,
              'chamfer "${labelOf(data.header)}"', data.edge);
            final feat = cadDoc.add(new ChamferFeature(src, data.distance.value / mmPerUnit, null, null, sel));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "linearPattern":
            final data = lines.get(path) ?? throw new ParametricError('Missing linear pattern at $path');
            final source = solidInput(data.source, path);
            if (data.count < 2) throw new ParametricError("Choose at least two instances");
            final feat = cadDoc.add(new LinearPatternFeature(source, data.count, data.spacing.value / mmPerUnit,
              resolveVector(data.direction, "pattern direction")));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "circularPattern":
            final data = circles.get(path) ?? throw new ParametricError('Missing circular pattern at $path');
            final source = solidInput(data.source, path);
            if (data.count < 2) throw new ParametricError("Choose at least two instances");
            if (data.span.value == 0 || Math.abs(data.span.value) > 2 * Math.PI)
              throw new ParametricError("Choose a nonzero span up to 360°");
            final datum = data.datum_axis == null ? null : datumAxisByRef(data.datum_axis, "pattern datum_axis");
            final axis = datum != null ? datum.direction : resolveVector(data.axis, "pattern axis");
            final origin = datum != null ? datum.origin : new Vector();
            final radial = data.radial == null ? (Math.abs(axis.x) > 0.999 ? Vector.Y() : Vector.X())
              : resolveVector(data.radial, "pattern radial direction");
            final feat = cadDoc.add(new PolarPatternFeature(source, data.count, data.radius.value / mmPerUnit,
              data.span.value, origin, axis, radial, data.orient, data.start.value));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "sweep":
            final data = sweeps.get(path) ?? throw new ParametricError('Missing sweep at $path');
            final profile = profileInput(data.profile, path);
            final edge = data.edge_name == null ? null : HxonEdgeSelector.recipe(data.edge_name,
              data.edge_geometry ?? "any");
            if (edge == null && data.edge_geometry != null) throw new ParametricError("Choose a named path edge");
            final spine = edge == null ? profileInput(data.path, path, true) : solidInput(data.path, path);
            if (profile == spine) throw new ParametricError("Choose a different path and profile");
            final feat = cadDoc.add(new SweepFeature(profile, spine, edge));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "loft":
            final data = lofts.get(path) ?? throw new ParametricError('Missing loft at $path');
            final sections:Array<Feature> = [];
            for (key in data.sections) {
              final section = profileInput(key, path);
              if (sections.contains(section)) throw new ParametricError("Each loft section must be distinct");
              sections.push(section);
            }
            final feat = cadDoc.add(new LoftFeature(sections, data.ruled));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "helix":
            final data = helices.get(path) ?? throw new ParametricError('Missing helix at $path');
            final label = labelOf(data.header);
            final datum = data.datum_axis == null ? null
              : datumAxisByRef(data.datum_axis, 'helix "$label" datum_axis');
            final axis = datum != null ? datum.direction : resolveVector(data.axis, 'helix "$label" axis');
            final origin = datum != null ? datum.origin : new Vector(data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit, data.origin_z.value / mmPerUnit);
            final xAxis = data.x_axis == null ? null : resolveVector(data.x_axis, 'helix "$label" x_axis');
            final radius = data.radius.value / mmPerUnit;
            final endRadius = data.end_radius == null ? radius : data.end_radius.value / mmPerUnit;
            final pitch:Null<Float> = data.pitch == null ? null : data.pitch.value / mmPerUnit;
            final height:Null<Float> = data.height == null ? null : data.height.value / mmPerUnit;
            final profFeat:Null<Feature> = if (data.profile != null) {
              if (data.wire_radius != null || data.wire_diameter != null)
                throw new ParametricError('helix "$label" cannot specify both profile and wire_radius/wire_diameter');
              profileInput(data.profile, 'helix "$label" profile');
            } else {
              null;
            };
            final wireRad:Null<Float> = if (profFeat != null) {
              null;
            } else if (data.wire_radius != null && data.wire_diameter != null) {
              throw new ParametricError('helix "$label" cannot specify both wire_radius and wire_diameter');
            } else if (data.wire_radius != null) {
              data.wire_radius.value / mmPerUnit;
            } else if (data.wire_diameter != null) {
              (data.wire_diameter.value / mmPerUnit) * 0.5;
            } else {
              throw new ParametricError('helix "$label" requires profile, wire_radius, or wire_diameter');
            };
            final helixTool = cadDoc.add(new HelixFeature(radius, endRadius, pitch, height, data.turns, wireRad,
              profFeat, origin, axis, xAxis, data.start_angle.value * (180.0 / Math.PI), data.left_handed,
              data.segments_per_turn));
            final outFeat:Feature = switch data.operation {
              case "new":
                if (data.target != null)
                  throw new ParametricError('helix "$label" target requires operation "fuse", "cut", or "common"');
                helixTool;
              case "fuse", "cut", "common":
                final targetKey = data.target
                  ?? throw new ParametricError('helix "$label" operation "${data.operation}" requires target');
                final targetFeat = solidInput(targetKey, 'helix "$label" target');
                helixTool.label = label + ".tool";
                if (bodyName != null) helixTool.group = bodyName;
                final op = switch data.operation {
                  case "fuse": BooleanOperation.Fuse;
                  case "cut": BooleanOperation.Cut;
                  default: BooleanOperation.Common;
                };
                cadDoc.add(new BooleanFeature(targetFeat, helixTool, op));
              case other:
                throw new ParametricError('helix "$label" unknown operation "$other"');
            };
            {
              header: data.header, outputFeature: outFeat, editableFeature: helixTool, isActive: data.active,
              isSolid: true
            };
          case "rib":
            final data = ribs.get(path) ?? throw new ParametricError('Missing rib at $path');
            final label = labelOf(data.header);
            if (data.path != null && data.profile != null)
              throw new ParametricError('rib "$label" cannot specify both path and profile');
            final section:Feature = if (data.path != null) {
              final p = profileInput(data.path, 'rib "$label" path', true);
              if (!(p is ConstrainedSketchFeature && p.openPath))
                throw new ParametricError('rib "$label" path requires an open_path constrained sketch');
              p;
            } else if (data.profile != null) {
              profileInput(data.profile, 'rib "$label" profile', false);
            } else if (data.source != null) {
              profileInput(data.source, 'rib "$label" source', true);
            } else {
              throw new ParametricError('rib "$label" requires path, profile, or source');
            };
            final isOpenWeb = section is ConstrainedSketchFeature && section.openPath;
            final depth:Null<Float> = data.depth == null ? null : data.depth.value / mmPerUnit;
            if (isOpenWeb && depth == null)
              throw new ParametricError('rib "$label" open-path web requires depth');
            final ribTool = cadDoc.add(new RibFeature(section, isOpenWeb, data.thickness.value / mmPerUnit, depth,
              data.draft.value * (180.0 / Math.PI), data.side, data.reversed));
            final outFeat:Feature = if (data.target != null) {
              final targetFeat = solidInput(data.target, 'rib "$label" target');
              ribTool.label = label + ".tool";
              if (bodyName != null) ribTool.group = bodyName;
              cadDoc.add(new BooleanFeature(targetFeat, ribTool, BooleanOperation.Fuse));
            } else {
              ribTool;
            };
            {
              header: data.header, outputFeature: outFeat, editableFeature: ribTool, isActive: data.active,
              isSolid: true
            };
          case "shell":
            final data = shells.get(path) ?? throw new ParametricError('Missing shell at $path');
            final source = solidInput(data.source, path);
            final shellAxis = resolveVector(data.face_axis, "opening normal");
            final rawThick = data.thickness.value / mmPerUnit;
            final hasOpenFaces = data.open_faces != null && data.open_faces.length > 0;
            final selection:SelectionRecipe = if (data.face_name != null) {
              HxonFaceSupport.recipe(shellAxis, data.face_name, "all", false);
            } else if (hasOpenFaces) {
              resolveShellOpenFaces(data.open_faces ?? [], shellAxis);
            } else {
              new SelectionRecipe("face", "plane", shellAxis, "max", shellAxis, 1);
            };
            final signedThick = PartFeatureSemantics.signedShellThickness(rawThick, data.outward, hasOpenFaces);
            final feat = cadDoc.add(new ShellFeature(source, signedThick, selection));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "draft":
            final data = drafts.get(path) ?? throw new ParametricError('Missing draft at $path');
            final source = solidInput(data.source, path);
            final selection = HxonFaceSupport.recipe(resolveVector(data.face_axis, "wall normal"), data.face_name,
              "all",
              false);
            final feat = cadDoc.add(new DraftFeature(source, selection, resolveVector(data.pull, "pull direction"),
              data.offset.value / mmPerUnit, data.angle.value));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "mirror":
            final data = mirrors.get(path) ?? throw new ParametricError('Missing mirror at $path');
            final source = solidInput(data.source, path);
            final datum = data.datum_plane == null ? null : datumPlaneByRef(data.datum_plane, "mirror datum_plane");
            final normal = datum != null ? datum.normal : resolveVector(data.normal, "mirror normal");
            final origin = datum != null ? datum.origin : normal.scale(data.offset.value / mmPerUnit);
            final feat = cadDoc.add(new MirrorFeature(source, origin, normal, data.mode));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "sheetBase":
            final data = sheetBases.get(path) ?? throw new ParametricError('Missing sheetBase at $path');
            requireSheetMetal("sheetBase").compileSheetBase(path, data, cadDoc, mmPerUnit, compileByRef);
          case "sheetFlange":
            final data = sheetFlanges.get(path) ?? throw new ParametricError('Missing sheetFlange at $path');
            requireSheetMetal("sheetFlange").compileSheetFlange(path, data, cadDoc, mmPerUnit, compileByRef);
          case "sheetHem":
            final data = sheetHems.get(path) ?? throw new ParametricError('Missing sheetHem at $path');
            requireSheetMetal("sheetHem").compileSheetHem(path, data, cadDoc, mmPerUnit, compileByRef);
          case "sheetRip":
            final data = sheetRips.get(path) ?? throw new ParametricError('Missing sheetRip at $path');
            requireSheetMetal("sheetRip").compileSheetRip(path, data, cadDoc, mmPerUnit, compileByRef);
          case "sheetCorner":
            final data = sheetCorners.get(path) ?? throw new ParametricError('Missing sheetCorner at $path');
            requireSheetMetal("sheetCorner").compileSheetCorner(path, data, cadDoc, mmPerUnit, compileByRef);
          case "boolean":
            final data = booleans.get(path);
            if (data == null) throw new ParametricError('Missing bound boolean at $path');
            final first = compileByRef(data.first, 'boolean "${labelOf(data.header)}" first');
            final second = compileByRef(data.second, 'boolean "${labelOf(data.header)}" second');
            final op = switch data.operation {
              case "fuse": BooleanOperation.Fuse;
              case "cut": BooleanOperation.Cut;
              case "common": BooleanOperation.Common;
              case other: throw new ParametricError('boolean "${labelOf(data.header)}" unknown operation "$other"');
            };
            final feat = cadDoc.add(new BooleanFeature(first, second, op));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          default:
            null;
        };

        building = previous;
        visiting.remove(rec.path);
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
          bodyName: bodyName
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
        }
      };

      if (producer == null) {
        for (rec in nodesInOrder) compileRecord(rec);
      }
      else {
        cadDoc.setOutput(visibleOutput(compileByRef(producer, "reference repair"), sheetMetal));
      }

      if (producer == null) {
        for (bodyInfo in bodyNodes) {
          final bodyData = bodyInfo.body;
          if (!bodyData.active) continue;
          final bodyLabel = labelOf(bodyData.header);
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
            : lastBodySolid;
          if (bodyOut != null) {
            final element = cadDoc.createElement(bodyLabel, visibleOutput(bodyOut, sheetMetal));
            final bodyId = bodyData.header.id;
            if (bodyId != null) elementsByBodyId.set(bodyId, element);
          }
        }
      }

      final explicitOutput = part.output;
      if (producer == null && explicitOutput != null) {
        cadDoc.setOutput(visibleOutput(resolveFeature(featureLookup, explicitOutput,
          'part "${labelOf(part.header)}" output'), sheetMetal));
      } else if (producer == null && lastSolidFeature != null) {
        cadDoc.setOutput(visibleOutput(lastSolidFeature, sheetMetal));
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
            throw new ParametricError('projectEdge #${edge.id}: ${edge.message}');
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
  static function checkSolidOperations(entries:Map<String, FeatureEntry>, ?checking:(String) -> Void):Void {
    for (entry in entries) {
      final feature = entry.outputFeature;
      if (feature.active && (entry.kind == "loft" || entry.kind == "sweep")) {
        if (checking != null) checking(entry.blockId ?? entry.path);
        final result = feature.currentShape() ?? throw new ParametricError("Missing profile operation result");
        if (result.subshapeCount(CadKit.ShapeKind.Solid) != 1 || !(result.volume() > 0))
          throw new ParametricError("Profiles must produce one solid");
      }
      if (feature.active && (entry.kind == "helix" || entry.kind == "rib")) {
        if (checking != null) checking(entry.blockId ?? entry.path);
        final result = feature.currentShape() ?? throw new ParametricError("Missing operation result");
        if (result.subshapeCount(CadKit.ShapeKind.Solid) < 1 || !(result.volume() > 0))
          throw new ParametricError('${entry.kind} must produce a positive-volume solid');
      }
      final hole = entry.kind == "hole";
      if ((!hole && entry.kind != "extrude") || !feature.active) continue;
      final pocket = feature is PocketFeature;
      final target = switch feature {
        case cut is PocketFeature: cut.target;
        case operation is BooleanFeature: operation.first;
        case _: continue;
      };
      if (checking != null) checking(entry.blockId ?? entry.path);
      final before = target.currentShape() ?? throw new ParametricError("Missing supporting solid");
      final after = feature.currentShape() ?? throw new ParametricError("Missing solid operation result");
      final count = after.subshapeCount(CadKit.ShapeKind.Solid);
      if (count == 0) throw new ParametricError("The operation would remove the entire solid");
      if (!hole && !pocket && count > before.subshapeCount(CadKit.ShapeKind.Solid))
        throw new ParametricError("The pad must join the supporting solid");
      final change = after.volume() - before.volume();
      if (!Math.isFinite(change) || ((hole || pocket) ? change >= 0 : change <= 0)) {
        throw new ParametricError(hole
          ? "Hole misses the supporting solid" : "The profile must overlap the supporting solid");
      }
    }
  }

  static function buildEdgeSelection(geometry:Null<String>,
      name:Null<String>,
      parallel:Null<Array<Float>>,
      position:Null<String>,
      axis:Null<Array<Float>>,
      expectedCount:Null<Int>,
      owner:String, ?edges:Array<cadkit.parametric.DocumentHxonSchema.HxonPartEdge>):Null<SelectionRecipe> {
    if (edges != null && edges.length > 0) {
      if (name != null || geometry != null || parallel != null || position != null || axis != null
        || (expectedCount != null && expectedCount != edges.length)) {
        throw new ParametricError('$owner has conflicting edge selectors or count');
      }
      return new SelectionSet([for (edge in edges) {
        if (edge.header.id == null) throw new ParametricError("Assign a persistent ID to each edge");
        HxonEdgeSelector.recipe(edge.edge_name, edge.edge_geometry);
      }]).recipe();
    }
    if (name != null) {
      if (parallel != null || position != null || axis != null || (expectedCount != null && expectedCount != 1))
        throw new ParametricError('$owner cannot combine edge_name with an edge query');
      return HxonEdgeSelector.recipe(name, geometry ?? "any");
    }
    if (geometry == null && parallel == null && position == null && axis == null && expectedCount == null) return null;
    final par = parallel == null ? null : resolveVector(parallel, '$owner edge_parallel');
    final ax = axis == null ? null : resolveVector(axis, '$owner edge_axis');
    return new SelectionRecipe("edge",
      geometry ?? "any",
      par,
      position ?? "all",
      ax,
      expectedCount ?? 1);
  }

  static function resolvePlane(name:String, x:Float, y:Float, z:Float):Plane {
    final base = switch name {
      case "XY": Plane.XY();
      case "XZ": Plane.XZ();
      case "YZ": Plane.YZ();
      case other: throw new ParametricError('Unsupported plane "$other" (expected XY, XZ, or YZ)');
    };
    if (x == 0.0 && y == 0.0 && z == 0.0) return base;
    return new Plane(new Vector(x, y, z), base.xDirection, base.normal);
  }

  static function offsetPlane(base:Plane, x:Float, y:Float, z:Float):Plane
    return HxonPartGraph.offsetPlane(base, x, y, z);

  static function compileDatumPlane(data:cadkit.parametric.DocumentHxonSchema.HxonPartDatumPlane,
      node:Block, _path:String, mmPerUnit:Float, cadDoc:Document,
      compileRefId:(String, String) -> FeatureId,
      datumPlaneByRef:(String, String) -> Plane):Plane {
    final owner = 'datumPlane "${labelOf(data.header)}"';
    final resolved = HxonPartGraph.resolveDatumPlane(data, mmPerUnit, datumPlaneByRef, d -> {
      final axis = d.face_axis ?? throw new ParametricError('$owner support requires face_axis');
      final normal = resolveVector(axis, '$owner face_axis');
      final sourceId = compileRefId(d.support ?? "", '$owner support');
      final source = cadDoc.featureById(sourceId) ?? throw new ParametricError('$owner support not found');
      final recipe = HxonFaceSupport.recipe(normal, d.face_name, d.face_position,
        node.field("face_position") != null);
      cadDoc.recompute();
      cadkit.sketch.FaceWorkplane.resolve(source.currentShape()
        ?? throw new ParametricError('$owner support has no solid'),
        recipe, cadkit.sketch.FaceWorkplane.xForNormal(normal), 0, false, new EvaluationContext(cadDoc));
    });
    if (resolved == null) throw new ParametricError('Invalid $owner configuration');
    return resolved;
  }

  static function resolveShellOpenFaces(tokens:Array<String>, axis:Vector):SelectionRecipe {
    return switch PartFeatureSemantics.resolveShellOpenFaces(tokens) {
      case Ok(AxisMax): new SelectionRecipe("face", "plane", axis, "max", axis, 1);
      case Ok(AxisMin): new SelectionRecipe("face", "plane", axis, "min", axis, 1);
      case Ok(AxisEnds): new SelectionRecipe("face", "plane", axis, "ends", axis, 2);
      case Ok(XMax): new SelectionRecipe("face", "plane", Vector.X(), "max", Vector.X(), 1);
      case Ok(XMin): new SelectionRecipe("face", "plane", Vector.X(), "min", Vector.X(), 1);
      case Ok(YMax): new SelectionRecipe("face", "plane", Vector.Y(), "max", Vector.Y(), 1);
      case Ok(YMin): new SelectionRecipe("face", "plane", Vector.Y(), "min", Vector.Y(), 1);
      case Ok(Closed): throw new ParametricError('Closed shell without removed faces is not supported by ShellFeature');
      case Err(reason): throw new ParametricError(reason);
    };
  }

  @:allow(cadkit.parametric.HxonReferenceRepair)
  static function resolveVector(values:Array<Float>, owner:String):Vector
    return HxonPartGraph.requireVector(values, owner);

  static function resolveFeature(map:Map<String, Feature>, key:String, owner:String):Feature {
    final found = map.get(key);
    if (found != null) return found;
    throw new ParametricError('Unknown feature reference "$key" in $owner');
  }

  static function featureIndex<T>(root:Array<T>, bodies:Array<HxonPartBody>,
      children:(HxonPartBody) -> Array<T>, header:(T) -> BlockHeader):Map<String, T>
    return HxonPartGraph.featureIndex(root, bodies, children, header);

  static function headerPath(header:BlockHeader):String return HxonPartGraph.headerPath(header);

  static function labelOf(header:BlockHeader):String return HxonPartGraph.labelOf(header);
}
