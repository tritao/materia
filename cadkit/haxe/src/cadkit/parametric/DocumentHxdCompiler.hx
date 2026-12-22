package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxdSchema.HxdPart;
import cadkit.parametric.DocumentHxdSchema.HxdPartBlock;
import cadkit.parametric.DocumentHxdSchema.HxdPartBody;
import cadkit.parametric.DocumentHxdSchema.HxdPartBoolean;
import cadkit.parametric.DocumentHxdSchema.HxdPartChamfer;
import cadkit.parametric.DocumentHxdSchema.HxdPartCylinder;
import cadkit.parametric.DocumentHxdSchema.HxdPartExtrude;
import cadkit.parametric.DocumentHxdSchema.HxdPartFillet;
import cadkit.parametric.DocumentHxdSchema.HxdPartHole;
import cadkit.parametric.DocumentHxdSchema.HxdPartProfile;
import cadkit.parametric.DocumentHxdSchema.HxdPartRevolve;
import cadkit.parametric.DocumentHxdSchema.HxdPartSketch;
import cadkit.parametric.features.BlockFeature;
import cadkit.parametric.features.BooleanFeature;
import cadkit.parametric.features.BooleanOperation;
import cadkit.parametric.features.ChamferFeature;
import cadkit.parametric.features.CylinderAlongFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.HoleFeature;
import cadkit.parametric.features.ProfileFeature;
import cadkit.parametric.features.ProfileFeature.ProfileEdge;
import cadkit.parametric.features.RevolveFeature;
import cadkit.parametric.features.SketchFeature;
import spatialkit.LengthUnit;
import std.document.Block;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.HxdPath;

typedef FeatureEntry = {
  final kind:String;
  final path:String;
  final blockId:Null<String>;
  final label:String;
  final outputFeature:Feature;
  final editableFeature:Feature;
  final bodyName:Null<String>;
}

typedef CompileOutput = {
  final document:Document;
  final mmPerUnit:Float;
  final entriesByPath:Map<String, FeatureEntry>;
  final entriesByBlockId:Map<String, FeatureEntry>;
  final elementsByBodyId:Map<String, Element>;
}

/** Bound `.part.hxd` AST compiler producing a live `cadkit.parametric.Document`. */
@:allow(cadkit.parametric.DocumentHxd)
@:allow(cadkit.parametric.DocumentHxdProjection)
class DocumentHxdCompiler {
  static function compile(binding:Binding<HxdPart>):Result<CompileOutput, String> {
    final part = binding.value;
    final metresPerUnit = try {
      LengthUnit.metresPerUnit(part.length_unit);
    } catch (error:Exception) {
      return Err('part "${labelOf(part.header)}" invalid length_unit "${part.length_unit}": ${error.message}');
    };
    final mmPerUnit = metresPerUnit * 1000.0;

    // Index all typed feature structs by their 2-segment block path so we can compile
    // in exact source authoring order (walking binding.document.roots[0].children).
    final sketches = new Map<String, HxdPartSketch>();
    final profiles = new Map<String, HxdPartProfile>();
    final blocks = new Map<String, HxdPartBlock>();
    final cylinders = new Map<String, HxdPartCylinder>();
    final extrudes = new Map<String, HxdPartExtrude>();
    final revolves = new Map<String, HxdPartRevolve>();
    final holes = new Map<String, HxdPartHole>();
    final fillets = new Map<String, HxdPartFillet>();
    final chamfers = new Map<String, HxdPartChamfer>();
    final booleans = new Map<String, HxdPartBoolean>();
    final bodies = new Map<String, HxdPartBody>();

    function indexFeatures(s:Array<HxdPartSketch>,
        p:Array<HxdPartProfile>,
        b:Array<HxdPartBlock>,
        c:Array<HxdPartCylinder>,
        e:Array<HxdPartExtrude>,
        r:Array<HxdPartRevolve>,
        h:Array<HxdPartHole>,
        f:Array<HxdPartFillet>,
        ch:Array<HxdPartChamfer>,
        bo:Array<HxdPartBoolean>):Void {
      for (item in s) sketches.set(headerPath(item.header), item);
      for (item in p) profiles.set(headerPath(item.header), item);
      for (item in b) blocks.set(headerPath(item.header), item);
      for (item in c) cylinders.set(headerPath(item.header), item);
      for (item in e) extrudes.set(headerPath(item.header), item);
      for (item in r) revolves.set(headerPath(item.header), item);
      for (item in h) holes.set(headerPath(item.header), item);
      for (item in f) fillets.set(headerPath(item.header), item);
      for (item in ch) chamfers.set(headerPath(item.header), item);
      for (item in bo) booleans.set(headerPath(item.header), item);
    }

    indexFeatures(part.sketch,
      part.profile,
      part.block,
      part.cylinder,
      part.extrude,
      part.revolve,
      part.hole,
      part.fillet,
      part.chamfer,
      part.boolean);
    for (body in part.body) {
      bodies.set(headerPath(body.header), body);
      indexFeatures(body.sketch,
        body.profile,
        body.block,
        body.cylinder,
        body.extrude,
        body.revolve,
        body.hole,
        body.fillet,
        body.chamfer,
        body.boolean);
    }

    final cadDoc = new Document(null, true, part.length_unit);
    final entriesByPath = new Map<String, FeatureEntry>();
    final entriesByBlockId = new Map<String, FeatureEntry>();
    final featureLookup = new Map<String, Feature>();
    final elementsByBodyId = new Map<String, Element>();
    var lastSolidFeature:Null<Feature> = null;

    // Collect every authored feature block with its enclosing body label so we can resolve
    // feature dependencies topologically (e.g. after StructureTransaction.Move appends a block).
    final nodesInOrder:Array<{node:Block, path:String, bodyName:Null<String>}> = [];
    final nodeLookup = new Map<String, {node:Block, path:String, bodyName:Null<String>}>();
    final bodyNodes:Array<{block:Block, body:HxdPartBody, featurePaths:Array<String>}> = [];

    function registerNode(node:Block, bodyName:Null<String>):Void {
      final path = HxdPath.blockPath(node);
      final rec = {node: node, path: path, bodyName: bodyName};
      nodesInOrder.push(rec);
      final label = node.labels.length > 0 ? node.labels[0] : (node.id ?? node.kind);
      nodeLookup.set(label, rec);
      nodeLookup.set(HxdPath.slug(label), rec);
      nodeLookup.set(path, rec);
      final id = node.id;
      if (id != null) nodeLookup.set(id, rec);
    }

    final rootBlock = binding.document.roots[0];
    for (child in rootBlock.children) {
      if (child.kind == "param") continue;
      if (child.kind == "body") {
        final bodyPath = HxdPath.blockPath(child);
        final bodyData = bodies.get(bodyPath);
        if (bodyData == null) return Err('Missing bound body at $bodyPath');
        final bodyLabel = labelOf(bodyData.header);
        final featurePaths:Array<String> = [];
        for (featNode in child.children) {
          registerNode(featNode, bodyLabel);
          featurePaths.push(HxdPath.blockPath(featNode));
        }
        bodyNodes.push({block: child, body: bodyData, featurePaths: featurePaths});
        continue;
      }
      registerNode(child, null);
    }

    final visiting = new Map<String, Bool>();
    final compiledSolids = new Map<String, Bool>();

    try {
      var compileRecord:({node: Block, path: String, bodyName: Null<String>}) -> Void = _ -> {};
      function compileByRef(key:String, owner:String):Feature {
        final existing = featureLookup.get(key) ?? featureLookup.get(HxdPath.slug(key));
        if (existing != null) return existing;
        final targetRec = nodeLookup.get(key) ?? nodeLookup.get(HxdPath.slug(key));
        if (targetRec == null) throw new ParametricError('Unknown feature reference "$key" in $owner');
        compileRecord(targetRec);
        return resolveFeature(featureLookup, key, owner);
      }

      compileRecord = function(rec:{node:Block, path:String, bodyName:Null<String>}):Void {
        if (entriesByPath.exists(rec.path)) return;
        if (visiting.exists(rec.path)) throw new ParametricError('Cyclic feature dependency involving ${rec.path}');
        visiting.set(rec.path, true);
        final node = rec.node;
        final path = rec.path;
        final bodyName = rec.bodyName;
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
            final plane = resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit,
              data.z.value / mmPerUnit);
            final feat = cadDoc.add(new SketchFeature(data.profile,
              data.width.value / mmPerUnit,
              data.height.value / mmPerUnit,
              plane,
              data.radius.value / mmPerUnit));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:false
            };
          case "profile":
            final data = profiles.get(path);
            if (data == null) throw new ParametricError('Missing bound profile at $path');
            if (data.vertex.length < 3)
              throw new ParametricError('profile "${labelOf(data.header)}" requires at least 3 vertex blocks');
            final plane = resolvePlane(data.plane, data.x.value / mmPerUnit, data.y.value / mmPerUnit,
              data.z.value / mmPerUnit);
            final edges:Array<ProfileEdge> = [];
            for (i in 0...data.vertex.length) {
              final cur = data.vertex[i];
              final nxt = data.vertex[(i + 1) % data.vertex.length];
              final from = new Vector(cur.u.value / mmPerUnit, cur.v.value / mmPerUnit, 0);
              final to = new Vector(nxt.u.value / mmPerUnit, nxt.v.value / mmPerUnit, 0);
              edges.push(ProfileEdge.Named(HxdPath.slug(labelOf(cur.header)),
                ProfileEdge.Straight(from, to)));
            }
            final feat = cadDoc.add(new ProfileFeature(edges, plane));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:false
            };
          case "block":
            final data = blocks.get(path);
            if (data == null) throw new ParametricError('Missing bound block at $path');
            final feat = cadDoc.add(new BlockFeature(data.x.value / mmPerUnit,
              data.y.value / mmPerUnit,
              data.z.value / mmPerUnit,
              data.align));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "cylinder":
            final data = cylinders.get(path);
            if (data == null) throw new ParametricError('Missing bound cylinder at $path');
            final axis = resolveVector(data.axis, 'cylinder "${labelOf(data.header)}" axis');
            final origin = new Vector(data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit,
              data.origin_z.value / mmPerUnit);
            final feat = cadDoc.add(new CylinderAlongFeature(origin,
              axis,
              data.radius.value / mmPerUnit,
              data.from.value / mmPerUnit,
              data.to.value / mmPerUnit));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "extrude":
            final data = extrudes.get(path);
            if (data == null) throw new ParametricError('Missing bound extrude at $path');
            final src = compileByRef(data.source, 'extrude "${labelOf(data.header)}" source');
            final dir = resolveVector(data.direction, 'extrude "${labelOf(data.header)}" direction');
            final feat = cadDoc.add(ExtrudeFeature.along(src,
              data.amount.value / mmPerUnit,
              dir,
              data.reversed,
              data.symmetric));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "revolve":
            final data = revolves.get(path);
            if (data == null) throw new ParametricError('Missing bound revolve at $path');
            final src = compileByRef(data.source, 'revolve "${labelOf(data.header)}" source');
            final axis = resolveVector(data.axis, 'revolve "${labelOf(data.header)}" axis');
            final feat = cadDoc.add(new RevolveFeature(src,
              data.origin_x.value / mmPerUnit,
              data.origin_y.value / mmPerUnit,
              data.origin_z.value / mmPerUnit,
              axis.x,
              axis.y,
              axis.z,
              data.angle.value));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "hole":
            final data = holes.get(path);
            if (data == null) throw new ParametricError('Missing bound hole at $path');
            final target = compileByRef(data.target, 'hole "${labelOf(data.header)}" target');
            final faceAxis = resolveVector(data.face_axis, 'hole "${labelOf(data.header)}" face_axis');
            final xDir = perpendicularAxis(faceAxis);
            final faceSel = new SelectionRecipe("face", "plane", faceAxis, data.face_position, faceAxis, 1);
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
              header:data.header, outputFeature:outFeat, editableFeature:holeTool, isActive:data.active, isSolid:true
            };
          case "fillet":
            final data = fillets.get(path);
            if (data == null) throw new ParametricError('Missing bound fillet at $path');
            final src = compileByRef(data.source, 'fillet "${labelOf(data.header)}" source');
            final sel = buildEdgeSelection(data.edge_geometry,
              data.edge_parallel,
              data.edge_position,
              data.edge_axis,
              data.expected_count,
              'fillet "${labelOf(data.header)}"');
            final feat = cadDoc.add(new FilletFeature(src, data.radius.value / mmPerUnit, null, null, sel));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          case "chamfer":
            final data = chamfers.get(path);
            if (data == null) throw new ParametricError('Missing bound chamfer at $path');
            final src = compileByRef(data.source, 'chamfer "${labelOf(data.header)}" source');
            final sel = buildEdgeSelection(data.edge_geometry,
              data.edge_parallel,
              data.edge_position,
              data.edge_axis,
              data.expected_count,
              'chamfer "${labelOf(data.header)}"');
            final feat = cadDoc.add(new ChamferFeature(src, data.distance.value / mmPerUnit, null, null, sel));
            {
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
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
              header:data.header, outputFeature:feat, editableFeature:feat, isActive:data.active, isSolid:true
            };
          default:
            null;
        };

        visiting.remove(rec.path);
        if (built == null) return;
        final header = built.header;
        final outputFeature = built.outputFeature;
        final editableFeature = built.editableFeature;
        final isActive = built.isActive;
        final isSolid = built.isSolid;
        final label = labelOf(header);
        outputFeature.label = label;
        if (bodyName != null) outputFeature.group = bodyName;
        if (!isActive) {
          cadDoc.setFeatureActive(editableFeature, false);
          if (outputFeature != editableFeature) cadDoc.setFeatureActive(outputFeature, false);
        }

        final entry:FeatureEntry = {
          kind: node.kind,
          path: path,
          blockId: header.id,
          label: label,
          outputFeature: outputFeature,
          editableFeature: editableFeature,
          bodyName: bodyName
        };
        entriesByPath.set(path, entry);
        final id = header.id;
        if (id != null) entriesByBlockId.set(id, entry);
        indexFeature(featureLookup, header, path, outputFeature);
        if (isSolid && isActive) {
          compiledSolids.set(path, true);
          lastSolidFeature = outputFeature;
        }
      };

      for (rec in nodesInOrder) compileRecord(rec);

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
          final element = cadDoc.createElement(bodyLabel, bodyOut);
          final bodyId = bodyData.header.id;
          if (bodyId != null) elementsByBodyId.set(bodyId, element);
        }
      }

      final explicitOutput = part.output;
      if (explicitOutput != null) {
        cadDoc.setOutput(resolveFeature(featureLookup, explicitOutput, 'part "${labelOf(part.header)}" output'));
      } else if (lastSolidFeature != null) {
        cadDoc.setOutput(lastSolidFeature);
      }

      cadDoc.recompute();
      return Ok({
        document: cadDoc,
        mmPerUnit: mmPerUnit,
        entriesByPath: entriesByPath,
        entriesByBlockId: entriesByBlockId,
        elementsByBodyId: elementsByBodyId
      });
    } catch (error:Exception) {
      if (!cadDoc.isClosed()) cadDoc.close();
      return Err(error.message);
    }
  }

  static function buildEdgeSelection(geometry:Null<String>,
      parallel:Null<Array<Float>>,
      position:Null<String>,
      axis:Null<Array<Float>>,
      expectedCount:Null<Int>,
      owner:String):Null<SelectionRecipe> {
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
      case "XY", "xy": Plane.XY();
      case "XZ", "xz": Plane.XZ();
      case "YZ", "yz": Plane.YZ();
      case other: throw new ParametricError('Unsupported plane "$other" (expected XY, XZ, or YZ)');
    };
    if (x == 0.0 && y == 0.0 && z == 0.0) return base;
    return new Plane(new Vector(x, y, z), base.xDirection, base.normal);
  }

  static function resolveVector(values:Array<Float>, owner:String):Vector {
    if (values.length != 3) throw new ParametricError('$owner requires 3 vector components');
    final vec = new Vector(values[0], values[1], values[2]);
    if (vec.length() < 1e-12) throw new ParametricError('$owner vector must not be zero');
    return vec.normalized();
  }

  static function perpendicularAxis(normal:Vector):Vector {
    final helper = Math.abs(normal.z) < 0.9 ? Vector.Z() : Vector.X();
    return helper.subtract(normal.scale(helper.dot(normal))).normalized();
  }

  static function indexFeature(map:Map<String, Feature>,
      header:BlockHeader,
      path:String,
      feature:Feature):Void {
    final label = labelOf(header);
    map.set(label, feature);
    map.set(HxdPath.slug(label), feature);
    map.set(path, feature);
    final id = header.id;
    if (id != null) map.set(id, feature);
  }

  static function resolveFeature(map:Map<String, Feature>, key:String, owner:String):Feature {
    final exact = map.get(key);
    if (exact != null) return exact;
    final bySlug = map.get(HxdPath.slug(key));
    if (bySlug != null) return bySlug;
    throw new ParametricError('Unknown feature reference "$key" in $owner');
  }

  static function headerPath(header:BlockHeader):String {
    final label = header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
    return header.kind + "." + HxdPath.slug(label);
  }

  static function labelOf(header:BlockHeader):String {
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);
  }
}
