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
import cadkit.ir.PartFeatureSemantics;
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
  static function baseSolid(feature:Feature, ?extensions:Array<PartHxonExtension>):Null<Feature> {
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

  static function compile(binding:Binding<HxonPart>, ?onFailure:(String) -> Void,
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
    final entriesByPath = Map<String, FeatureEntry>();
    final entriesByBlockId = Map<String, FeatureEntry>();
    final featureLookup = Map<String, Feature>();
    final elementsByBodyId = Map<String, Element>();
    final datumPlanes = Map<String, Plane>();
    final datumAxes = Map<String, DatumAxisData>();
    final datumPathsDone = Map<String, Bool>();
    var lastSolidFeature:Null<Feature> = null;
    final lastSolidByBody = Map<String, Feature>();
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
    for (child in rootBlock.children) {
      if (child.kind == "param" || child.kind == "port" || child.kind == "facet") {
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

    final visiting = Map<String, Bool>();
    final compiledSolids = Map<String, Bool>();
    var building:Null<String> = null;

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
            final origin = Vector(data.origin_x.value / mmPerUnit, data.origin_y.value / mmPerUnit,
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
            if (data == null) throw ParametricError('Missing bound sketch at $path');
            final plane = data.datum_plane != null
              ? offsetPlane(datumPlaneByRef(data.datum_plane, 'sketch "$path" datum_plane'),
              data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit)
              : resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit, data.z.value / mmPerUnit);
            final outerPrim = switch PartFeatureSemantics.resolveSketchPrimitive({
              profile: data.profile,
              cx: 0.0,
              cy: 0.0,
              width: data.width == null ? null : data.width.value / mmPerUnit,
              height: data.height == null ? null : data.height.value / mmPerUnit,
              length: data.length == null ? null : data.length.value / mmPerUnit,
              radius: data.radius == null ? null : data.radius.value / mmPerUnit,
              diameter: data.diameter == null ? null : data.diameter.value / mmPerUnit,
              x1: data.x1 == null ? null : data.x1.value / mmPerUnit,
              y1: data.y1 == null ? null : data.y1.value / mmPerUnit,
              x2: data.x2 == null ? null : data.x2.value / mmPerUnit,
              y2: data.y2 == null ? null : data.y2.value / mmPerUnit,
              centerToCenter: data.center_to_center,
              sides: data.sides == null ? null : data.sides * 1.0,
              acrossFlats: data.across_flats == null ? null : data.across_flats.value / mmPerUnit,
              inscribed: data.inscribed,
              circumscribed: data.circumscribed,
              rx: data.rx == null ? null : data.rx.value / mmPerUnit,
              ry: data.ry == null ? null : data.ry.value / mmPerUnit,
              majorRadius: data.major_radius == null ? null : data.major_radius.value / mmPerUnit,
              minorRadius: data.minor_radius == null ? null : data.minor_radius.value / mmPerUnit,
              angleDeg: data.angle.value * (180.0 / Math.PI)
            }) {
              case Ok(p): p;
              case Err(reason): throw ParametricError('sketch "${labelOf(data.header)}": $reason');
            };
            final cutouts:Array<PartFeatureSemantics.ResolvedSketchPrimitive2D> = [];
            for (cut in data.cutout) {
              if (!cut.active) continue;
              final cPrim = switch PartFeatureSemantics.resolveSketchPrimitive({
                profile: cut.profile,
                cx: cut.x.value / mmPerUnit,
                cy: cut.y.value / mmPerUnit,
                width: cut.width == null ? null : cut.width.value / mmPerUnit,
                height: cut.height == null ? null : cut.height.value / mmPerUnit,
                length: cut.length == null ? null : cut.length.value / mmPerUnit,
                radius: cut.radius == null ? null : cut.radius.value / mmPerUnit,
                diameter: cut.diameter == null ? null : cut.diameter.value / mmPerUnit,
                x1: cut.x1 == null ? null : cut.x1.value / mmPerUnit,
                y1: cut.y1 == null ? null : cut.y1.value / mmPerUnit,
                x2: cut.x2 == null ? null : cut.x2.value / mmPerUnit,
                y2: cut.y2 == null ? null : cut.y2.value / mmPerUnit,
                centerToCenter: cut.center_to_center,
                sides: cut.sides == null ? null : cut.sides * 1.0,
                acrossFlats: cut.across_flats == null ? null : cut.across_flats.value / mmPerUnit,
                inscribed: cut.inscribed,
                circumscribed: cut.circumscribed,
                rx: cut.rx == null ? null : cut.rx.value / mmPerUnit,
                ry: cut.ry == null ? null : cut.ry.value / mmPerUnit,
                majorRadius: cut.major_radius == null ? null : cut.major_radius.value / mmPerUnit,
                minorRadius: cut.minor_radius == null ? null : cut.minor_radius.value / mmPerUnit,
                angleDeg: cut.angle.value * (180.0 / Math.PI)
              }) {
                case Ok(p): p;
                case Err(reason): throw ParametricError('cutout "${labelOf(cut.header)}": $reason');
              };
              cutouts.push(cPrim);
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
              final recipe = buildEdgeSelection({
                geometry: p.edge_geometry,
                name: p.edge_name,
                parallel: p.edge_parallel,
                position: p.edge_position,
                axis: p.edge_axis,
                expectedCount: 1
              }, 'projectEdge #$key') ?? throw ParametricError('Missing selector for projectEdge #$key');
              {
                key: key, source: source, recipe: recipe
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
                  ? solidInput(data.target, 'extrude "$extLabel" target')
                  : (sketch.support ?? throw ParametricError("Pad and pocket require a face sketch"));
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
                final prevSolid = bodyName != null ? lastSolidByBody.get(bodyName) : lastSolidFeature;
                final target = data.target != null
                  ? solidInput(data.target, 'extrude "$extLabel" target')
                  : (prevSolid ?? throw ParametricError('extrude "$extLabel" requires a target solid'));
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
            final target = compileByRef(data.target, 'hole "$label" target');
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
            if (boltCircle == null) {
              final holeTool = cadDoc.add(HoleFeature(target,
                {
                  selection: faceSel,
                  xDirection: xDir,
                  x: centerX,
                  y: centerY,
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
              holeTool.label = label + (data.cut ? ".tool" : "");
              if (bodyName != null) holeTool.group = bodyName;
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
                final tool = cadDoc.add(HoleFeature(target,
                  {
                    selection: faceSel,
                    xDirection: xDir,
                    x: c.x,
                    y: c.y,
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
                tool.label = '$label.bc$idx';
                if (bodyName != null) tool.group = bodyName;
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
            final src = compileByRef(data.source, 'fillet "${labelOf(data.header)}" source');
            final radiusVal = switch PartFeatureSemantics.validateFinishAmount("fillet",
              data.radius.value / mmPerUnit) {
                case Ok(v): v;
                case Err(reason): throw ParametricError('fillet "${labelOf(data.header)}" $reason');
              };
            final sel = buildEdgeSelection({
              geometry: data.edge_geometry,
              name: data.edge_name,
              parallel: data.edge_parallel,
              position: data.edge_position,
              axis: data.edge_axis,
              expectedCount: data.expected_count,
              edges: data.edge
            }, 'fillet "${labelOf(data.header)}"');
            final feat = cadDoc.add(FilletFeature(src, radiusVal, null, null, sel));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "chamfer":
            final data = chamfers.get(path);
            if (data == null) throw ParametricError('Missing bound chamfer at $path');
            final src = compileByRef(data.source, 'chamfer "${labelOf(data.header)}" source');
            final distVal = switch PartFeatureSemantics.validateFinishAmount("chamfer",
              data.distance.value / mmPerUnit) {
                case Ok(v): v;
                case Err(reason): throw ParametricError('chamfer "${labelOf(data.header)}" $reason');
              };
            final sel = buildEdgeSelection({
              geometry: data.edge_geometry,
              name: data.edge_name,
              parallel: data.edge_parallel,
              position: data.edge_position,
              axis: data.edge_axis,
              expectedCount: data.expected_count,
              edges: data.edge
            }, 'chamfer "${labelOf(data.header)}"');
            final feat = cadDoc.add(ChamferFeature(src, distVal, null, null, sel));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "linearPattern":
            final data = lines.get(path) ?? throw ParametricError('Missing linear pattern at $path');
            final source = solidInput(data.source, path);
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
            final source = solidInput(data.source, path);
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
                final targetFeat = solidInput(targetKey, 'helix "$label" target');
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
            final outFeat:Feature = if (data.target != null) {
              final targetFeat = solidInput(data.target, 'rib "$label" target');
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
            final targetFeat = solidInput(data.target, 'thread "$label" target');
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
              segmentsPerTurn: data.segments_per_turn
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
            final source = solidInput(data.source, path);
            final shellAxis = resolveVector(data.face_axis, "opening normal");
            final rawThick = data.thickness.value / mmPerUnit;
            final hasOpenFaces = data.open_faces != null && data.open_faces.length > 0;
            final selection:SelectionRecipe = if (data.face_name != null) {
              HxonFaceSupport.recipe(shellAxis, data.face_name, "all", false);
            } else if (hasOpenFaces) {
              resolveShellOpenFaces(data.open_faces ?? [], shellAxis);
            } else {
              SelectionRecipe("face", "plane", shellAxis, "max", shellAxis, 1);
            };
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
            final source = solidInput(data.source, path);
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
            final source = solidInput(data.source, path);
            final datum = data.datum_plane == null ? null : datumPlaneByRef(data.datum_plane, "mirror datum_plane");
            final normal = datum != null ? datum.normal : resolveVector(data.normal, "mirror normal");
            final origin = datum != null ? datum.origin : normal.scale(data.offset.value / mmPerUnit);
            final modeToken = switch PartFeatureSemantics.parseMirrorMode(data.mode) {
              case Ok(m): PartFeatureSemantics.mirrorModeToken(m);
              case Err(reason): throw ParametricError('mirror "${labelOf(data.header)}": $reason');
            };
            final feat = cadDoc.add(MirrorFeature(source, origin, normal, modeToken));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          case "split":
            final data = splits.get(path) ?? throw ParametricError('Missing split at $path');
            final splitLabel = labelOf(data.header);
            final prevSolid = bodyName != null ? lastSolidByBody.get(bodyName) : lastSolidFeature;
            final target = data.target != null
              ? solidInput(data.target, 'split "$splitLabel" target')
              : (prevSolid ?? throw ParametricError('split "$splitLabel" requires a target solid'));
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
              rawKeep: data.keep
            }) {
              case Ok(v): v;
              case Err(reason): throw ParametricError('split "$splitLabel": $reason');
            };
            final feat = cadDoc.add(SplitFeature(target, Vector(resolved.ox, resolved.oy, resolved.oz),
              Vector(resolved.nx, resolved.ny, resolved.nz), resolved.keepNegative));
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
            final feat = cadDoc.add(BooleanFeature(first, second, op));
            {
              header: data.header, outputFeature: feat, editableFeature: feat, isActive: data.active, isSolid: true
            };
          default:
            final ext = extensionByKind.get(node.kind);
            if (ext != null) {
              ext.compileBlock(node.kind, path, node, part, cadDoc, mmPerUnit, compileByRef);
            } else if (node.kind == "sheetBase" || node.kind == "sheetFlange" || node.kind == "sheetCut"
              || node.kind == "sheetHem" || node.kind == "sheetRip" || node.kind == "sheetCorner") {
              throw ParametricError('Extension block "${node.kind}" requires a registered PartHxonExtension (use SheetHxon.parse or pass SheetHxon.extensions())');
            } else {
              null;
            }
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
          if (bodyName != null) lastSolidByBody.set(bodyName, outputFeature);
        }
      };

      if (producer == null) {
        for (rec in nodesInOrder) compileRecord(rec);
      }
      else {
        cadDoc.setOutput(visibleOutput(compileByRef(producer, "reference repair"), extensions));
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
            final element = cadDoc.createElement(bodyLabel, visibleOutput(bodyOut, extensions));
            final bodyId = bodyData.header.id;
            if (bodyId != null) elementsByBodyId.set(bodyId, element);
          }
        }
      }

      final explicitOutput = part.output;
      if (producer == null && explicitOutput != null) {
        cadDoc.setOutput(visibleOutput(resolveFeature(featureLookup, explicitOutput,
          'part "${labelOf(part.header)}" output'), extensions));
      } else if (producer == null && lastSolidFeature != null) {
        cadDoc.setOutput(visibleOutput(lastSolidFeature, extensions));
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
      if (!Math.isFinite(change) || (cutLike ? change >= 0 : change <= 0)) {
        throw ParametricError(hole
          ? "Hole misses the supporting solid" : "The profile must overlap the supporting solid");
      }
    }
  }

  static function buildEdgeSelection(input:{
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

  @:allow(cadkit.parametric.HxonReferenceRepair)
  static function resolveVector(values:Array<Float>, owner:String):Vector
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

  static function labelOf(header:BlockHeader):String return HxonPartGraph.labelOf(header);
}
