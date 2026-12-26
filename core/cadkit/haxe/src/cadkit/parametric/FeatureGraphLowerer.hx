package cadkit.parametric;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartBody;
import cadkit.parametric.DocumentHxonSchema.HxonPartConstrained;
import cadkit.parametric.DocumentHxonSchema.HxonPartProfile;
import cadkit.parametric.DocumentHxonSchema.HxonPartSketch;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ProfileCurve;
import cadkit.sketch.SketchProfile;
import componentkit.Blueprint.BlueprintFeature;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Units;
import std.expression.Value;
import std.schema.BlockHeader;
import std.schema.HxonDocument;
import std.schema.HxonPath;

/** Pure-data result of lowering a `.part.hxon` document into unified `FeatureGraph` IR. */
struct LoweredFeatureGraph {
  public final features:ReadonlyArray<BlueprintFeature>;
  public final outputFeatureId:String;
  public final tagPrefix:String;
}

typedef LoweredFaceHole = {
  final u:Float;
  final v:Float;
  final r:Float;
}

typedef LoweredBoxMeta = {
  final xmin:Float;
  final xmax:Float;
  final ymin:Float;
  final ymax:Float;
  final zmin:Float;
  final zmax:Float;
  final faceHoles:Map<String, Array<LoweredFaceHole>>;
}

typedef LoweredPoint2D = {
  final x:Float;
  final y:Float;
}

typedef LoweredProfile2D = {
  final plane:Plane;
  final shapeKind:String;
  final isRectangle:Bool;
  final isCircle:Bool;
  final width:Float;
  final height:Float;
  final radius:Float;
  final outer:Array<LoweredPoint2D>;
  final holes:Array<Array<LoweredPoint2D>>;
}

/** Pre-solved constrained sketch profile supplied during live drag fast previews. */
typedef SolvedSketchProfile = {
  final profile:LoweredProfile2D;
  final supportId:Null<String>;
}

/**
 * Lowers supported `.part.hxon` documents (`block`, `cylinder`, primitive `sketch` including
 * `rectangle`/`circle`/`rounded-rectangle`/`slot` + `extrude` / `revolve`, polygonal `profile` +
 * `extrude` / `revolve`, unconstrained polygon `constrained` sketches with optional inner cutouts +
 * `extrude` / `revolve`, `plain`/`counterbore` `hole`, `boolean`, `linearPattern`,
 * `circularPattern`) into pure-data `BlueprintFeature` IR so `BlueprintCompiler` evaluates them
 * through the exact same single-call native C++ batch executor (both OCCT and Manifold) as
 * procedural `FeatureGraph` blueprints.
 *
 * Documents containing advanced B-Rep operations not yet in the flat batch IR (constraint-solved
 * sketches, arcs/circles in constrained sketches, fillets, chamfers, sweeps, lofts, shells,
 * drafts, mirrors, countersunk/tapped holes, non-mm units, or suppressed features)
 * return `null` and fall back cleanly to `DocumentHxon`.
 */
class FeatureGraphLowerer {
  /** Parse a `.part.hxon` source string and attempt to lower it into `FeatureGraph` IR.
      Returns `Ok(null)` when the document requires the full `DocumentHxon` B-Rep pipeline.
      Optional `solvedProfiles` supply pre-solved constrained sketches (including arcs/circles and
      face attachments) for sub-millisecond Manifold live-drag previews; optional `targetOutputId`
      targets a specific mid-history feature instead of the final part output. */
  public static function tryLowerSource(source:String,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String):Result<Null<LoweredFeatureGraph>, String> {
    final hxon = try DocumentHxonSchema.open(source, Units.metricMm());
    return Ok(tryLowerDocument(hxon, solvedProfiles, targetOutputId));
  }

  /** Sample an already-solved `ConstrainedSketchFeature` (lines, arcs, circles, inner cutouts) into
      a 2D polygonal `SolvedSketchProfile` suitable for Manifold fast-preview lowering. */
  public static function profileFromSolvedSketch(feature:ConstrainedSketchFeature, ?supportId:String,
      arcSegments:Int = 32):Null<SolvedSketchProfile> {
    if (feature.openPath) return null;
    final solved = feature.solvedSketch();
    if (solved == null) return null;
    final authored = feature.sketch();
    for (e in authored.viewEntities())
      if (!e.construction && (e.kind == "ellipse" || e.kind == "ellipseArc" || e.kind == "spline"
        || e.kind == "conic")) return null;
    try {
      final geom = SketchProfile.geometry(authored, solved);
      final regions = geom.regions();
      if (regions.length != 1) return null;
      final region = regions[0];
      final outerRaw = sampleProfileLoop(region.outer(), arcSegments);
      if (!isValidSimpleLoop(outerRaw)) return null;
      final outer = signedArea2D(outerRaw) >= 0.0 ? outerRaw : reverseLoop(outerRaw);
      final holes:Array<Array<LoweredPoint2D>> = [];
      for (holeCurves in region.holes()) {
        final raw = sampleProfileLoop(holeCurves, arcSegments);
        if (!isValidSimpleLoop(raw)) return null;
        holes.push(signedArea2D(raw) <= 0.0 ? raw : reverseLoop(raw));
      }
      return {
        profile: {
          plane: feature.workplane(),
          shapeKind: "",
          isRectangle: false,
          isCircle: false,
          width: 0.0,
          height: 0.0,
          radius: 0.0,
          outer: outer,
          holes: holes
        },
        supportId: supportId
      };
    } catch (_:Exception) {
      return null;
    }
  }

  static function sampleProfileLoop(curves:ReadonlyArray<ProfileCurve>, arcSegments:Int):Array<LoweredPoint2D> {
    final pts:Array<LoweredPoint2D> = [];
    final segs = arcSegments < 8 ? 8 : arcSegments;
    for (curve in curves) {
      if (curve.through != null) {
        final through = curve.through;
        for (i in 0...(through.length - 1)) pts.push({x: through[i].x, y: through[i].y});
      } else if (curve.center != null) {
        final c = curve.center;
        final steps = Math.max(4, Math.ceil(Math.abs(curve.sweep) / (2.0 * Math.PI) * segs)).toInt();
        for (i in 0...steps) {
          final angle = curve.startAngle + curve.sweep * (i / steps);
          pts.push({x: c.x + curve.radius * Math.cos(angle), y: c.y + curve.radius * Math.sin(angle)});
        }
      } else {
        pts.push({x: curve.start.x, y: curve.start.y});
      }
    }
    return pts;
  }

  /** Attempt to lower an already-bound `HxonDocument<HxonPart>` into `FeatureGraph` IR. */
  public static function tryLowerDocument(hxon:HxonDocument<HxonPart>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String):Null<LoweredFeatureGraph> {
    final part = hxon.value;
    if (part.length_unit != "mm") return null;
    if (part.pinnedAsset.length > 0) return null;

    final blocks = featureIndex(part.block, part.body, body -> body.block, item -> item.header);
    final cylinders = featureIndex(part.cylinder, part.body, body -> body.cylinder, item -> item.header);
    final sketches = featureIndex(part.sketch, part.body, body -> body.sketch, item -> item.header);
    final profiles = featureIndex(part.profile, part.body, body -> body.profile, item -> item.header);
    final constraineds = featureIndex(part.constrained, part.body, body -> body.constrained, item -> item.header);
    final extrudes = featureIndex(part.extrude, part.body, body -> body.extrude, item -> item.header);
    final revolves = featureIndex(part.revolve, part.body, body -> body.revolve, item -> item.header);
    final holes = featureIndex(part.hole, part.body, body -> body.hole, item -> item.header);
    final booleans = featureIndex(part.boolean, part.body, body -> body.boolean, item -> item.header);
    final linearPatterns = featureIndex(part.linearPattern, part.body, body -> body.linearPattern, item -> item.header);
    final circularPatterns = featureIndex(part.circularPattern, part.body, body -> body.circularPattern,
      item -> item.header);
    final datumPlaneDefs = featureIndex(part.datumPlane, part.body, body -> body.datumPlane, item -> item.header);
    final datumAxisDefs = featureIndex(part.datumAxis, part.body, body -> body.datumAxis, item -> item.header);
    final datumPlanes = new Map<String, Plane>();
    final datumAxes = new Map<String, cadkit.parametric.DocumentHxonCompiler.DatumAxisData>();
    final datumLookup = new Map<String, {node:Block, path:String}>();
    final datumVisiting = new Map<String, Bool>();
    final bodies = new Map<String, HxonPartBody>();
    for (body in part.body) bodies.set(headerPath(body.header), body);

    function registerDatum(node:Block):Void {
      final path = HxonPath.blockPath(node);
      final rec = {node: node, path: path};
      datumLookup.set(path, rec);
      if (node.id != null) datumLookup.set(node.id, rec);
    }
    for (child in hxon.document.roots[0].children) {
      if (child.kind == "datumPlane" || child.kind == "datumAxis") registerDatum(child);
      else if (child.kind == "body") {
        for (featNode in child.children)
          if (featNode.kind == "datumPlane" || featNode.kind == "datumAxis") registerDatum(featNode);
      }
    }

    var resolveDatumPlaneRef:(String, String) -> Null<Plane> = (_, _) -> null;
    resolveDatumPlaneRef = function(key:String, _owner:String):Null<Plane> {
      final existing = datumPlanes.get(key);
      if (existing != null) return existing;
      final rec = datumLookup.get(key);
      if (rec == null || rec.node.kind != "datumPlane" || datumVisiting.exists(rec.path)) return null;
      final def = datumPlaneDefs.get(rec.path);
      if (def == null || !def.active) return null;
      datumVisiting.set(rec.path, true);
      final resolved = HxonPartGraph.resolveDatumPlane(def, 1.0, resolveDatumPlaneRef, null);
      datumVisiting.remove(rec.path);
      if (resolved == null) return null;
      datumPlanes.set(rec.path, resolved);
      if (def.header.id != null) datumPlanes.set(def.header.id, resolved);
      return resolved;
    };

    function resolveDatumAxisRef(key:String):Null<cadkit.parametric.DocumentHxonCompiler.DatumAxisData> {
      final existing = datumAxes.get(key);
      if (existing != null) return existing;
      final rec = datumLookup.get(key);
      if (rec == null || rec.node.kind != "datumAxis") return null;
      final def = datumAxisDefs.get(rec.path);
      if (def == null || !def.active) return null;
      final resolved = HxonPartGraph.resolveDatumAxis(def, 1.0);
      if (resolved == null) return null;
      datumAxes.set(rec.path, resolved);
      if (def.header.id != null) datumAxes.set(def.header.id, resolved);
      return resolved;
    }

    final nodesInOrder:Array<{node:Block, path:String}> = [];
    final nodeLookup = new Map<String, {node:Block, path:String}>();
    final profileLookup = new Map<String, LoweredProfile2D>();
    final profileSupportLookup = new Map<String, String>();

    function registerProfile(path:String, id:Null<String>, profile:LoweredProfile2D,
        ?supportId:String):Void {
      profileLookup.set(path, profile);
      if (id != null) profileLookup.set(id, profile);
      if (supportId != null) {
        profileSupportLookup.set(path, supportId);
        if (id != null) profileSupportLookup.set(id, supportId);
      }
    }

    function registerNode(node:Block):Bool {
      if (node.kind == "datumPlane" || node.kind == "datumAxis") return true;
      if (node.kind == "sketch") {
        final path = HxonPath.blockPath(node);
        final data = sketches.get(path);
        if (data == null || !data.active) return false;
        final plane = data.datum_plane != null
          ? {
            final dp = resolveDatumPlaneRef(data.datum_plane, path);
            dp == null ? null : HxonPartGraph.offsetPlane(dp, data.x.value, data.y.value, data.z.value);
          }
            : resolveSketchPlane(data.plane, data.x.value, data.y.value, data.z.value);
        final lowered = plane == null ? null : lowerSketchProfile(data, plane);
        if (lowered == null) return false;
        registerProfile(path, node.id, lowered);
        return true;
      }
      if (node.kind == "profile") {
        final path = HxonPath.blockPath(node);
        final data = profiles.get(path);
        if (data == null || !data.active) return false;
        final plane = data.datum_plane != null
          ? {
            final dp = resolveDatumPlaneRef(data.datum_plane, path);
            dp == null ? null : HxonPartGraph.offsetPlane(dp, data.x.value, data.y.value, data.z.value);
          }
            : resolveSketchPlane(data.plane, data.x.value, data.y.value, data.z.value);
        final lowered = plane == null ? null : lowerPolygonProfile(data, plane);
        if (lowered == null) return false;
        registerProfile(path, node.id, lowered);
        return true;
      }
      if (node.kind == "constrained") {
        final path = HxonPath.blockPath(node);
        final data = constraineds.get(path);
        if (data == null || !data.active) return false;
        final cached = solvedProfiles == null ? null
          : ((node.id != null ? solvedProfiles.get(node.id) : null) ?? solvedProfiles.get(path));
        if (cached != null) {
          registerProfile(path, node.id, cached.profile, cached.supportId);
          return true;
        }
        final datumPlane = data.datum_plane == null ? null : resolveDatumPlaneRef(data.datum_plane, path);
        if (data.datum_plane != null && datumPlane == null) return false;
        final lowered = lowerUnconstrainedPolygonSketch(data, datumPlane);
        if (lowered == null) return false;
        registerProfile(path, node.id, lowered);
        return true;
      }
      if (node.kind != "block" && node.kind != "cylinder" && node.kind != "extrude" && node.kind != "revolve"
        && node.kind != "hole" && node.kind != "boolean" && node.kind != "linearPattern"
        && node.kind != "circularPattern") {
        return false;
      }
      final path = HxonPath.blockPath(node);
      final rec = {node: node, path: path};
      nodesInOrder.push(rec);
      final id = node.id;
      if (id != null) nodeLookup.set(id, rec);
      return true;
    }

    final rootBlock = hxon.document.roots[0];
    for (child in rootBlock.children) {
      if (child.kind == "param" || child.kind == "port" || child.kind == "facet") continue;
      if (child.kind == "body") {
        final bodyPath = HxonPath.blockPath(child);
        final bodyData = bodies.get(bodyPath);
        if (bodyData == null || !bodyData.active) return null;
        for (featNode in child.children) {
          if (!registerNode(featNode)) return null;
        }
        continue;
      }
      if (!registerNode(child)) return null;
    }

    if (nodesInOrder.length == 0) return null;

    final loweredFeatures:Array<BlueprintFeature> = [];
    final idByPath = new Map<String, String>();
    final idByRef = new Map<String, String>();
    final boxMetaById = new Map<String, LoweredBoxMeta>();
    final consumed = new Map<String, Bool>();
    final visiting = new Map<String, Bool>();
    var lastSolidId:Null<String> = null;
    var failed = false;

    var lowerRecord:({node: Block, path: String}) -> Null<String> = _ -> null;

    function resolveRef(key:String):Null<String> {
      final existing = idByRef.get(key);
      if (existing != null) return existing;
      final targetRec = nodeLookup.get(key);
      if (targetRec == null) return null;
      return lowerRecord(targetRec);
    }

    lowerRecord = function(rec:{node:Block, path:String}):Null<String> {
      if (failed) return null;
      final existing = idByPath.get(rec.path);
      if (existing != null) return existing;
      if (visiting.exists(rec.path)) {
        failed = true;
        return null;
      }
      visiting.set(rec.path, true);

      final node = rec.node;
      final path = rec.path;
      final featId = node.id ?? path;

      switch node.kind {
        case "block":
          final data = blocks.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          final sx = data.x.value;
          final sy = data.y.value;
          final sz = data.z.value;
          if (!Math.isFinite(sx) || !Math.isFinite(sy) || !Math.isFinite(sz) || sx <= 0.0 || sy <= 0.0 || sz <= 0.0) {
            failed = true;
            return null;
          }
          if (data.align.length != 3) {
            failed = true;
            return null;
          }
          final x0 = alignStart(sx, data.align[0]);
          final y0 = alignStart(sy, data.align[1]);
          final z0 = alignStart(sz, data.align[2]);
          if (x0 == null || y0 == null || z0 == null) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, "box", [
            "x" => Number(sx, "length"),
            "y" => Number(sy, "length"),
            "z" => Number(sz, "length"),
            "align" => List([Text(data.align[0]), Text(data.align[1]), Text(data.align[2])])
          ]));
          boxMetaById.set(featId, {
            xmin: x0,
            xmax: x0 + sx,
            ymin: y0,
            ymax: y0 + sy,
            zmin: z0,
            zmax: z0 + sz,
            faceHoles: new Map()
          });

        case "cylinder":
          final data = cylinders.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          final radius = data.radius.value;
          final fromVal = data.from.value;
          final toVal = data.to.value;
          final da = data.datum_axis != null ? resolveDatumAxisRef(data.datum_axis) : null;
          if (data.datum_axis != null && da == null) {
            failed = true;
            return null;
          }
          final axis = da != null ? da.direction : normalizeVector(data.axis);
          final ox = da != null ? da.origin.x : data.origin_x.value;
          final oy = da != null ? da.origin.y : data.origin_y.value;
          final oz = da != null ? da.origin.z : data.origin_z.value;
          if (axis == null || !Math.isFinite(radius) || !Math.isFinite(fromVal) || !Math.isFinite(toVal)
            || radius <= 0.0 || toVal <= fromVal) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, "cylinder", [
            "radius" => Number(radius, "length"),
            "from" => Number(fromVal, "length"),
            "to" => Number(toVal, "length"),
            "origin_x" => Number(ox, "length"),
            "origin_y" => Number(oy, "length"),
            "origin_z" => Number(oz, "length"),
            "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")])
          ]));

        case "extrude":
          final data = extrudes.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          final prof = profileLookup.get(data.source);
          if (prof == null) {
            failed = true;
            return null;
          }
          final plane = prof.plane;
          final amount = data.amount.value;
          if (!Math.isFinite(amount) || amount <= 0.0) {
            failed = true;
            return null;
          }
          final isPad = data.operation == "pad";
          final isPocket = data.operation == "pocket";
          if (data.operation != "new" && !isPad && !isPocket) {
            failed = true;
            return null;
          }
          final supportRef = isPad || isPocket ? profileSupportLookup.get(data.source) : null;
          final supportSolidId = supportRef == null ? null : resolveRef(supportRef);
          if ((isPad || isPocket) && supportSolidId == null) {
            failed = true;
            return null;
          }
          final rawDir = (isPad || isPocket) ? plane.normal : normalizeVector(data.direction);
          if (rawDir == null) {
            failed = true;
            return null;
          }
          final dirDotNormal = rawDir.dot(plane.normal);
          if (Math.abs(dirDotNormal) < 1.0 - 1e-9) {
            failed = true;
            return null;
          }
          final sign = (isPocket ? -1.0 : 1.0) * (data.reversed ? -1.0 : 1.0);
          final extrudeDir = rawDir.scale(sign);
          final snappedDir = snapCardinalAxis(rawDir);
          final toolId = (isPad || isPocket) ? featId + "__tool" : featId;
          if (prof.isRectangle && snappedDir != null && !isPad && !isPocket) {
            final w = prof.width;
            final h = prof.height;
            final snappedExtrude = snappedDir.scale(sign);
            final halfSpan = plane.xDirection.scale(w * 0.5).add(plane.yDirection.scale(h * 0.5));
            final hx = Math.abs(halfSpan.x);
            final hy = Math.abs(halfSpan.y);
            final hz = Math.abs(halfSpan.z);
            final startVec = data.symmetric ? snappedExtrude.scale(-amount * 0.5) : new Vector(0.0, 0.0, 0.0);
            final endVec = data.symmetric ? snappedExtrude.scale(amount * 0.5) : snappedExtrude.scale(amount);
            final xmin = plane.origin.x - hx + Math.min(startVec.x, endVec.x);
            final xmax = plane.origin.x + hx + Math.max(startVec.x, endVec.x);
            final ymin = plane.origin.y - hy + Math.min(startVec.y, endVec.y);
            final ymax = plane.origin.y + hy + Math.max(startVec.y, endVec.y);
            final zmin = plane.origin.z - hz + Math.min(startVec.z, endVec.z);
            final zmax = plane.origin.z + hz + Math.max(startVec.z, endVec.z);
            loweredFeatures.push(new BlueprintFeature(toolId, "box", [
              "x" => Number(xmax - xmin, "length"),
              "y" => Number(ymax - ymin, "length"),
              "z" => Number(zmax - zmin, "length"),
              "ox" => Number(xmin, "length"),
              "oy" => Number(ymin, "length"),
              "oz" => Number(zmin, "length"),
              "align" => List([Text("min"), Text("min"), Text("min")])
            ]));
            boxMetaById.set(toolId, {
              xmin: xmin,
              xmax: xmax,
              ymin: ymin,
              ymax: ymax,
              zmin: zmin,
              zmax: zmax,
              faceHoles: new Map()
            });
          } else if (prof.isCircle && !isPad && !isPocket) {
            final radius = prof.width;
            final fromVal = data.symmetric ? -amount * 0.5 : 0.0;
            final toVal = data.symmetric ? amount * 0.5 : amount;
            loweredFeatures.push(new BlueprintFeature(toolId, "cylinder", [
              "radius" => Number(radius, "length"),
              "from" => Number(fromVal, "length"),
              "to" => Number(toVal, "length"),
              "origin_x" => Number(plane.origin.x, "length"),
              "origin_y" => Number(plane.origin.y, "length"),
              "origin_z" => Number(plane.origin.z, "length"),
              "axis" => List([Number(extrudeDir.x, ""), Number(extrudeDir.y, ""), Number(extrudeDir.z, "")])
            ]));
          } else if (prof.shapeKind == "rounded_rect" || prof.shapeKind == "slot") {
            final signedNormalDir = extrudeDir.dot(plane.normal) >= 0.0 ? 1.0 : -1.0;
            final origin = data.symmetric
              ? plane.origin.add(plane.normal.scale(-amount * 0.5))
              : plane.origin;
            final heightVal = data.symmetric ? amount : amount * signedNormalDir;
            final featFields:Map<String, Value> = [
              "shape" => Text(prof.shapeKind),
              "height" => Number(heightVal, "length"),
              "x" => Number(origin.x, "length"),
              "y" => Number(origin.y, "length"),
              "z" => Number(origin.z, "length"),
              "xAxis" => List([
                Number(plane.xDirection.x, ""),
                Number(plane.xDirection.y, ""),
                Number(plane.xDirection.z, "")
              ]),
              "axis" => List([Number(plane.normal.x, ""), Number(plane.normal.y, ""), Number(plane.normal.z, "")])
            ];
            if (prof.shapeKind == "rounded_rect") {
              featFields.remove("shape");
              featFields.set("profile", Record([
                "shape" => Text("rounded_rect"),
                "width" => Number(prof.width, "length"),
                "height" => Number(prof.height, "length"),
                "radius" => Number(prof.radius, "length")
              ]));
            } else {
              featFields.set("length", Number(prof.width, "length"));
              featFields.set("width", Number(prof.height, "length"));
            }
            loweredFeatures.push(new BlueprintFeature(toolId, "extrude", featFields));
          } else {
            // General 2D polygonal profile (with optional inner cutouts) lowered to native Extrude op!
            final signedNormalDir = extrudeDir.dot(plane.normal) >= 0.0 ? 1.0 : -1.0;
            final nudge = isPocket ? 0.02 : (isPad ? 0.01 : 0.0);
            final baseOrigin = data.symmetric
              ? plane.origin.add(plane.normal.scale(-amount * 0.5))
              : plane.origin.add(plane.normal.scale(-signedNormalDir * nudge));
            final totalAmt = data.symmetric ? amount : (amount + nudge);
            final heightVal = data.symmetric ? totalAmt : totalAmt * signedNormalDir;
            final featFields:Map<String, Value> = [
              "points" => encodePoint2DList(prof.outer),
              "height" => Number(heightVal, "length"),
              "x" => Number(baseOrigin.x, "length"),
              "y" => Number(baseOrigin.y, "length"),
              "z" => Number(baseOrigin.z, "length"),
              "xAxis" => List([
                Number(plane.xDirection.x, ""),
                Number(plane.xDirection.y, ""),
                Number(plane.xDirection.z, "")
              ]),
              "axis" => List([Number(plane.normal.x, ""), Number(plane.normal.y, ""), Number(plane.normal.z, "")])
            ];
            if (prof.holes.length > 0) {
              featFields.set("holes", List([for (holeLoop in prof.holes) encodePoint2DList(holeLoop)]));
            }
            loweredFeatures.push(new BlueprintFeature(toolId, "extrude", featFields));
          }
          if ((isPad || isPocket) && supportSolidId != null) {
            loweredFeatures.push(new BlueprintFeature(featId, isPad ? "fuse" : "cut", [
              "first" => Text(supportSolidId),
              "second" => Text(toolId)
            ]));
            consumed.set(supportSolidId, true);
            consumed.set(toolId, true);
          }

        case "revolve":
          final data = revolves.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          final prof = profileLookup.get(data.source);
          if (prof == null) {
            failed = true;
            return null;
          }
          final profOuter:Array<LoweredPoint2D> = if (prof.outer.length >= 3) {
            prof.outer;
          } else if (prof.shapeKind == "rounded_rect") {
            [for (pt in BlueprintCompiler.tessellateRoundedRect(prof.width, prof.height, prof.radius)) {
              x: pt.x,
              y: pt.y
            }];
          } else if (prof.shapeKind == "slot") {
            [for (pt in BlueprintCompiler.tessellateSlot(prof.width, prof.height)) {x: pt.x, y: pt.y}];
          } else if (prof.shapeKind == "circle") {
            [for (pt in BlueprintCompiler.tessellateCircle(prof.width)) {x: pt.x, y: pt.y}];
          } else {
            [];
          };
          if (profOuter.length < 3) {
            failed = true;
            return null;
          }
          final da = data.datum_axis != null ? resolveDatumAxisRef(data.datum_axis) : null;
          if (data.datum_axis != null && da == null) {
            failed = true;
            return null;
          }
          var axisDir = da != null ? da.direction : normalizeVector(data.axis);
          final angleRad = data.angle.value;
          if (axisDir == null || !Math.isFinite(angleRad) || Math.abs(angleRad) <= 1e-9) {
            failed = true;
            return null;
          }
          var angleDeg = angleRad * (180.0 / Math.PI);
          if (angleDeg < 0.0) {
            axisDir = axisDir.scale(-1.0);
            angleDeg = -angleDeg;
          }
          if (angleDeg > 360.0 + 1e-6) {
            failed = true;
            return null;
          }
          if (angleDeg > 360.0) angleDeg = 360.0;

          final axOrigin = da != null
            ? da.origin
            : new Vector(data.origin_x.value, data.origin_y.value, data.origin_z.value);
          if (!Math.isFinite(axOrigin.x) || !Math.isFinite(axOrigin.y) || !Math.isFinite(axOrigin.z)) {
            failed = true;
            return null;
          }
          final plane = prof.plane;
          // The revolution axis must lie inside the profile's plane to define a meridian half-plane.
          if (Math.abs(axisDir.dot(plane.normal)) > 1e-9
            || Math.abs(axOrigin.subtract(plane.origin).dot(plane.normal)) > 1e-6) {
            failed = true;
            return null;
          }
          var radialDir = plane.normal.cross(axisDir).normalized();
          var allNonNeg = true;
          var allNonPos = true;
          final rawOuter:Array<LoweredPoint2D> = [];
          for (pt in profOuter) {
            final world = plane.toWorld(new Vector(pt.x, pt.y, 0.0));
            final rel = world.subtract(axOrigin);
            final r = rel.dot(radialDir);
            final z = rel.dot(axisDir);
            if (r < -1e-9) allNonNeg = false;
            if (r > 1e-9) allNonPos = false;
            rawOuter.push({x: r, y: z});
          }
          if (!allNonNeg && !allNonPos) {
            // Profile crosses the revolution axis -> fall back to DocumentHxon.
            failed = true;
            return null;
          }
          final flipRadial = !allNonNeg && allNonPos;
          if (flipRadial) radialDir = radialDir.scale(-1.0);
          final rzOuter:Array<LoweredPoint2D> = [];
          for (pt in rawOuter) {
            final r = flipRadial ? -pt.x : pt.x;
            rzOuter.push({x: r < 0.0 ? 0.0 : r, y: pt.y});
          }
          final rzHoles:Array<Array<LoweredPoint2D>> = [];
          for (holeLoop in prof.holes) {
            final projected:Array<LoweredPoint2D> = [];
            for (pt in holeLoop) {
              final world = plane.toWorld(new Vector(pt.x, pt.y, 0.0));
              final rel = world.subtract(axOrigin);
              final r = rel.dot(radialDir);
              final z = rel.dot(axisDir);
              if (r <= 1e-9) {
                failed = true;
                return null;
              }
              projected.push({x: r, y: z});
            }
            rzHoles.push(projected);
          }

          final revFields:Map<String, Value> = [
            "points" => encodePoint2DList(rzOuter),
            "angle" => Number(angleDeg, ""),
            "x" => Number(axOrigin.x, "length"),
            "y" => Number(axOrigin.y, "length"),
            "z" => Number(axOrigin.z, "length"),
            "axis" => List([Number(axisDir.x, ""), Number(axisDir.y, ""), Number(axisDir.z, "")]),
            "xAxis" => List([Number(radialDir.x, ""), Number(radialDir.y, ""), Number(radialDir.z, "")])
          ];
          if (rzHoles.length > 0) {
            revFields.set("holes", List([for (holeLoop in rzHoles) encodePoint2DList(holeLoop)]));
          }
          loweredFeatures.push(new BlueprintFeature(featId, "revolve", revFields));

        case "hole":
          final data = holes.get(path);
          if (data == null || !data.active || !data.cut
            || (data.style != "plain" && data.style != "counterbore") || data.face_name != null) {
            failed = true;
            return null;
          }
          if (data.mode != "through-all" && data.mode != "blind") {
            failed = true;
            return null;
          }
          if (data.face_position != "max" && data.face_position != "min") {
            failed = true;
            return null;
          }
          final targetId = resolveRef(data.target);
          if (targetId == null) {
            failed = true;
            return null;
          }
          final targetBox = boxMetaById.get(targetId);
          if (targetBox == null) {
            failed = true;
            return null;
          }
          final rawAxis = normalizeVector(data.face_axis);
          if (rawAxis == null) {
            failed = true;
            return null;
          }
          final snappedAxis = snapCardinalAxis(rawAxis);
          if (snappedAxis == null) {
            failed = true;
            return null;
          }
          final normal = data.face_position == "max" ? snappedAxis : snappedAxis.scale(-1.0);
          final faceKey = cardinalFaceKey(normal);
          final oppNormal = normal.scale(-1.0);
          final oppFaceKey = cardinalFaceKey(oppNormal);

          final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
          final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
          final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
          final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
          final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
          final hz = (targetBox.zmax - targetBox.zmin) * 0.5;

          final xDir = DocumentHxon.holeXDirection(normal);
          final yDir = normal.cross(xDir);
          final faceCenter = new Vector(cx + normal.x * hx, cy + normal.y * hy, cz + normal.z * hz);
          final halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
          final halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
          final span = 2.0 * (Math.abs(normal.x) * hx + Math.abs(normal.y) * hy + Math.abs(normal.z) * hz);

          final isCounterbore = data.style == "counterbore";
          final diameter = data.diameter.value;
          final hr = diameter * 0.5;
          final depth = data.depth.value;
          final recessDia = isCounterbore ? data.recess_diameter.value : 0.0;
          final recessDepth = isCounterbore ? data.recess_depth.value : 0.0;
          final rr = recessDia * 0.5;
          if (!Math.isFinite(diameter) || hr <= 0.0 || !Math.isFinite(data.x.value) || !Math.isFinite(data.y.value)) {
            failed = true;
            return null;
          }
          if (data.mode == "blind" && (!Math.isFinite(depth) || depth <= 0.0 || depth >= span - 1e-3)) {
            failed = true;
            return null;
          }
          if (isCounterbore) {
            final maxRecessDepth = data.mode == "blind" ? depth - 1e-3 : span - 1e-3;
            if (!Math.isFinite(recessDia) || recessDia <= diameter || !Math.isFinite(recessDepth)
              || recessDepth <= 0.0 || recessDepth >= maxRecessDepth) {
              failed = true;
              return null;
            }
          }
          final entryRadius = isCounterbore ? rr : hr;

          // Exact area-weighted centroid of the trimmed planar face (matches OCCT FaceWorkplane.resolve).
          final existingHoles = targetBox.faceHoles.get(faceKey) ?? [];
          final faceArea = 4.0 * halfU * halfV;
          var removedArea = 0.0;
          var sumAu = 0.0;
          var sumAv = 0.0;
          for (h in existingHoles) {
            final a = Math.PI * h.r * h.r;
            removedArea += a;
            sumAu += a * h.u;
            sumAv += a * h.v;
          }
          final remainingArea = faceArea - removedArea;
          if (remainingArea <= 1e-6) {
            failed = true;
            return null;
          }
          final centroidU = -sumAu / remainingArea;
          final centroidV = -sumAv / remainingArea;
          final hu = centroidU + data.x.value;
          final hv = centroidV + data.y.value;

          // Require hole strictly inside face bounds and non-overlapping prior holes so centroid math is exact.
          if (Math.abs(hu) + entryRadius >= halfU - 1e-3 || Math.abs(hv) + entryRadius >= halfV - 1e-3) {
            failed = true;
            return null;
          }
          for (h in existingHoles) {
            final du = hu - h.u;
            final dv = hv - h.v;
            if (Math.sqrt(du * du + dv * dv) <= entryRadius + h.r + 1e-3) {
              failed = true;
              return null;
            }
          }

          final margin = Math.max(1e-7 * Math.max(1.0, span), 1e-7);
          final boreLength = data.mode == "blind" ? depth + margin : span + 2.0 * margin;
          final localOrigin = faceCenter.add(xDir.scale(hu)).add(yDir.scale(hv)).add(normal.scale(margin));
          final drillAxis = oppNormal;

          if (isCounterbore) {
            final boreId = featId + "$bore";
            loweredFeatures.push(new BlueprintFeature(boreId, "hole", [
              "target" => Text(targetId),
              "radius" => Number(hr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(drillAxis.x, ""), Number(drillAxis.y, ""), Number(drillAxis.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(boreLength, "length")
            ]));
            consumed.set(targetId, true);
            loweredFeatures.push(new BlueprintFeature(featId, "hole", [
              "target" => Text(boreId),
              "radius" => Number(rr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(drillAxis.x, ""), Number(drillAxis.y, ""), Number(drillAxis.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(recessDepth + margin, "length")
            ]));
            consumed.set(boreId, true);
          } else {
            loweredFeatures.push(new BlueprintFeature(featId, "hole", [
              "target" => Text(targetId),
              "radius" => Number(hr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(drillAxis.x, ""), Number(drillAxis.y, ""), Number(drillAxis.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(boreLength, "length")
            ]));
            consumed.set(targetId, true);
          }

          final nextMeta = cloneBoxMeta(targetBox);
          final nextFaceList = nextMeta.faceHoles.get(faceKey) ?? [];
          nextFaceList.push({u: hu, v: hv, r: entryRadius});
          nextMeta.faceHoles.set(faceKey, nextFaceList);
          if (data.mode == "through-all") {
            final oppCenter = new Vector(cx + oppNormal.x * hx, cy + oppNormal.y * hy, cz + oppNormal.z * hz);
            final oppXDir = DocumentHxon.holeXDirection(oppNormal);
            final oppYDir = oppNormal.cross(oppXDir);
            final rel = faceCenter.add(xDir.scale(hu)).add(yDir.scale(hv)).subtract(oppCenter);
            final oppList = nextMeta.faceHoles.get(oppFaceKey) ?? [];
            oppList.push({u: rel.dot(oppXDir), v: rel.dot(oppYDir), r: hr});
            nextMeta.faceHoles.set(oppFaceKey, oppList);
          }
          boxMetaById.set(featId, nextMeta);

        case "linearPattern":
          final data = linearPatterns.get(path);
          if (data == null || !data.active || data.count < 2 || data.count > 256) {
            failed = true;
            return null;
          }
          final spacing = data.spacing.value;
          final dir = normalizeVector(data.direction);
          if (dir == null || !Math.isFinite(spacing)) {
            failed = true;
            return null;
          }
          final sourceId = resolveRef(data.source);
          if (sourceId == null) {
            failed = true;
            return null;
          }
          final step = dir.scale(spacing);
          loweredFeatures.push(new BlueprintFeature(featId, "linear_pattern", [
            "source" => Text(sourceId),
            "count" => Number(data.count, ""),
            "step" => List([
              Number(step.x, "length"),
              Number(step.y, "length"),
              Number(step.z, "length")
            ]),
            "centered" => Boolean(true)
          ]));
          consumed.set(sourceId, true);

        case "circularPattern":
          final data = circularPatterns.get(path);
          if (data == null || !data.active || data.count < 2 || data.count > 256) {
            failed = true;
            return null;
          }
          final radius = data.radius.value;
          var spanRad = data.span.value;
          var startRad = data.start.value;
          if (!Math.isFinite(radius) || radius < 0.0 || !Math.isFinite(spanRad) || !Math.isFinite(startRad)
            || Math.abs(spanRad) <= 1e-9 || Math.abs(spanRad) > 2.0 * Math.PI + 1e-9) {
            failed = true;
            return null;
          }
          final da = data.datum_axis != null ? resolveDatumAxisRef(data.datum_axis) : null;
          if (data.datum_axis != null && da == null) {
            failed = true;
            return null;
          }
          var axis = da != null ? da.direction : normalizeVector(data.axis);
          final patOrigin = da != null ? da.origin : new Vector(0.0, 0.0, 0.0);
          if (axis == null) {
            failed = true;
            return null;
          }
          final rawRadial = data.radial == null
            ? (Math.abs(axis.x) > 0.999 ? Vector.Y() : Vector.X())
            : normalizeVector(data.radial);
          if (rawRadial == null) {
            failed = true;
            return null;
          }
          final projRadial = rawRadial.subtract(axis.scale(rawRadial.dot(axis)));
          if (projRadial.length() <= 1e-9) {
            failed = true;
            return null;
          }
          final radial = projRadial.normalized();
          if (spanRad < 0.0) {
            axis = axis.scale(-1.0);
            spanRad = -spanRad;
            startRad = -startRad;
          }
          var spanDeg = spanRad * (180.0 / Math.PI);
          if (spanDeg > 360.0) spanDeg = 360.0;
          final startDeg = startRad * (180.0 / Math.PI);
          final sourceId = resolveRef(data.source);
          if (sourceId == null) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, "circular_pattern", [
            "source" => Text(sourceId),
            "count" => Number(data.count, ""),
            "angle" => Number(spanDeg, ""),
            "startAngle" => Number(startDeg, ""),
            "radius" => Number(radius, "length"),
            "ox" => Number(patOrigin.x, "length"),
            "oy" => Number(patOrigin.y, "length"),
            "oz" => Number(patOrigin.z, "length"),
            "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
            "radial" => List([Number(radial.x, ""), Number(radial.y, ""), Number(radial.z, "")]),
            "orient" => Boolean(data.orient)
          ]));
          consumed.set(sourceId, true);

        case "boolean":
          final data = booleans.get(path);
          if (data == null || !data.active) {
            failed = true;
            return null;
          }
          if (data.operation != "fuse" && data.operation != "cut" && data.operation != "common") {
            failed = true;
            return null;
          }
          final firstId = resolveRef(data.first);
          final secondId = resolveRef(data.second);
          if (firstId == null || secondId == null) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, data.operation, [
            "first" => Text(firstId),
            "second" => Text(secondId)
          ]));
          consumed.set(firstId, true);
          consumed.set(secondId, true);

        default:
          failed = true;
          return null;
      }

      visiting.remove(rec.path);
      idByPath.set(path, featId);
      if (node.id != null) idByRef.set(node.id, featId);
      lastSolidId = featId;
      return featId;
    };

    for (rec in nodesInOrder) {
      if (lowerRecord(rec) == null || failed) return null;
    }

    final outputId = if (targetOutputId != null)(idByRef.get(targetOutputId) ?? idByPath.get(targetOutputId))
      else if (part.output != null) idByRef.get(part.output)
      else lastSolidId;
    if (outputId == null || loweredFeatures.length == 0) return null;

    if (targetOutputId == null) {
      // Require a single unconsumed output solid matching DocumentHxon's single-output semantics.
      var unconsumedCount = 0;
      var soleUnconsumed:Null<String> = null;
      for (feat in loweredFeatures) {
        if (!consumed.exists(feat.id)) {
          unconsumedCount++;
          soleUnconsumed = feat.id;
        }
      }
      if (unconsumedCount != 1 || soleUnconsumed != outputId) return null;
    }

    return new LoweredFeatureGraph(loweredFeatures, outputId, "hxon-");
  }

  static function resolveSketchPlane(name:String, x:Float, y:Float, z:Float):Null<Plane>
    return HxonPartGraph.basePlane(name, x, y, z);

  static function lowerSketchProfile(data:HxonPartSketch, plane:Plane):Null<LoweredProfile2D> {
    switch data.profile {
      case "rectangle":
        final w = data.width.value;
        final h = data.height.value;
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) return null;
        final hw = w * 0.5;
        final hh = h * 0.5;
        return {
          plane: plane,
          shapeKind: "rectangle",
          isRectangle: true,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [
            {x: -hw, y: -hh},
            {x: hw, y: -hh},
            {x: hw, y: hh},
            {x: -hw, y: hh}
          ],
          holes: []
        };
      case "circle":
        final r = data.width.value;
        if (!Math.isFinite(r) || r <= 0.0) return null;
        return {
          plane: plane,
          shapeKind: "circle",
          isRectangle: false,
          isCircle: true,
          width: r,
          height: r,
          radius: r,
          outer: [],
          holes: []
        };
      case "rounded-rectangle", "rounded_rect", "rounded_rectangle":
        final w = data.width.value;
        final h = data.height.value;
        final r = data.radius.value;
        if (!Math.isFinite(w) || !Math.isFinite(h) || !Math.isFinite(r) || w <= 0.0 || h <= 0.0 || r <= 0.0
          || r * 2.0 >= Math.min(w, h)) return null;
        return {
          plane: plane,
          shapeKind: "rounded_rect",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: r,
          outer: [],
          holes: []
        };
      case "slot":
        final w = data.width.value;
        final h = data.height.value;
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0 || w < h) return null;
        if (Math.abs(w - h) <= 1e-9) {
          final r = h * 0.5;
          return {
            plane: plane,
            shapeKind: "circle",
            isRectangle: false,
            isCircle: true,
            width: r,
            height: r,
            radius: r,
            outer: [],
            holes: []
          };
        }
        return {
          plane: plane,
          shapeKind: "slot",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [],
          holes: []
        };
      default:
        return null;
    }
  }

  static function lowerPolygonProfile(data:HxonPartProfile, plane:Plane):Null<LoweredProfile2D> {
    if (data.vertex.length < 3) return null;
    final outer:Array<LoweredPoint2D> = [];
    for (v in data.vertex) {
      final u = v.u.value;
      final w = v.v.value;
      if (!Math.isFinite(u) || !Math.isFinite(w)) return null;
      outer.push({x: u, y: w});
    }
    if (!isValidSimpleLoop(outer)) return null;
    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: outer,
      holes: []
    };
  }

  /**
   * Lowers an unconstrained pure-polygon `constrained` sketch (zero constraints, zero arcs/circles,
   * zero face attachment or external projections) consisting of 1 outer line loop plus 0 or more
   * strictly-nested inner cutout line loops. Any constrained or curved sketch returns `null` to
   * fall back to `DocumentHxon`.
   */
  static function lowerUnconstrainedPolygonSketch(data:HxonPartConstrained,
      ?datumPlane:Plane):Null<LoweredProfile2D> {
    if (data.open_path || data.support != null || data.projectEdge.length > 0) return null;
    if (data.arc.length > 0 || data.circle.length > 0) return null;
    if (data.fixed.length > 0 || data.horizontal.length > 0 || data.vertical.length > 0 || data.distance.length > 0
      || data.radius.length > 0 || data.horizontalDistance.length > 0 || data.verticalDistance.length > 0
      || data.lineDistance.length > 0 || data.diameter.length > 0 || data.arcLength.length > 0
      || data.angle.length > 0 || data.collinear.length > 0 || data.concentric.length > 0 || data.translated.length > 0
      || data.rotated.length > 0 || data.pointSymmetric.length > 0 || data.symmetric.length > 0
      || data.parallel.length > 0 || data.perpendicular.length > 0 || data.equal.length > 0 || data.tangent.length > 0
      || data.coincident.length > 0 || data.midpoint.length > 0 || data.pointOn.length > 0 || data.pattern.length > 0) {
      return null;
    }
    final plane = datumPlane != null
      ? HxonPartGraph.offsetPlane(datumPlane, data.x.value, data.y.value, data.z.value)
      : resolveSketchPlane(data.plane, data.x.value, data.y.value, data.z.value);
    if (plane == null) return null;

    final ptsById = new Map<String, LoweredPoint2D>();
    for (p in data.point) {
      final pid = p.header.id;
      if (pid == null) return null;
      final px = p.x.value;
      final py = p.y.value;
      if (!Math.isFinite(px) || !Math.isFinite(py)) return null;
      ptsById.set(pid, {x: px, y: py});
    }

    final adjacency = new Map<String, Array<String>>();
    var edgeCount = 0;
    for (l in data.line) {
      if (l.construction) continue;
      if (!ptsById.exists(l.start) || !ptsById.exists(l.end) || l.start == l.end) return null;
      final aList = adjacency.get(l.start) ?? [];
      aList.push(l.end);
      adjacency.set(l.start, aList);
      final bList = adjacency.get(l.end) ?? [];
      bList.push(l.start);
      adjacency.set(l.end, bList);
      edgeCount++;
    }
    if (edgeCount < 3) return null;

    // Every vertex participating in a simple closed polygon loop must have degree == 2.
    for (neighbors in adjacency) {
      if (neighbors.length != 2) return null;
    }

    final visited = new Map<String, Bool>();
    final loops:Array<Array<LoweredPoint2D>> = [];
    for (startId in adjacency.keys()) {
      if (visited.exists(startId)) continue;
      final loop:Array<LoweredPoint2D> = [];
      var prev = "";
      var curr = startId;
      while (true) {
        visited.set(curr, true);
        final pt = ptsById.get(curr);
        if (pt == null) return null;
        loop.push(pt);
        final nbrs = adjacency.get(curr);
        if (nbrs == null || nbrs.length != 2) return null;
        final next = (nbrs[0] == prev) ? nbrs[1] : nbrs[0];
        if (next == startId) break;
        if (visited.exists(next)) return null;
        prev = curr;
        curr = next;
      }
      if (!isValidSimpleLoop(loop)) return null;
      loops.push(loop);
    }
    if (loops.length == 0) return null;

    // Identify the largest-area loop as the outer boundary; remaining loops must lie strictly inside it.
    var outerIdx = 0;
    var maxArea = Math.abs(signedArea2D(loops[0]));
    for (i in 1...loops.length) {
      final a = Math.abs(signedArea2D(loops[i]));
      if (a > maxArea) {
        maxArea = a;
        outerIdx = i;
      }
    }
    final outer = signedArea2D(loops[outerIdx]) >= 0.0 ? loops[outerIdx] : reverseLoop(loops[outerIdx]);
    final holes:Array<Array<LoweredPoint2D>> = [];
    for (i in 0...loops.length) {
      if (i == outerIdx) continue;
      final candidate = loops[i];
      for (pt in candidate) {
        if (!pointInsideLoop2D(pt.x, pt.y, outer)) return null;
      }
      holes.push(signedArea2D(candidate) <= 0.0 ? candidate : reverseLoop(candidate));
    }

    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: outer,
      holes: holes
    };
  }

  static function encodePoint2DList(pts:Array<LoweredPoint2D>):Value {
    return List([for (pt in pts) List([Number(pt.x, "length"), Number(pt.y, "length")])]);
  }

  static function signedArea2D(pts:Array<LoweredPoint2D>):Float {
    var sum = 0.0;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      sum += a.x * b.y - b.x * a.y;
    }
    return 0.5 * sum;
  }

  static function reverseLoop(pts:Array<LoweredPoint2D>):Array<LoweredPoint2D> {
    final out:Array<LoweredPoint2D> = [];
    var i = pts.length - 1;
    while (i >= 0) {
      out.push(pts[i]);
      i--;
    }
    return out;
  }

  static function isValidSimpleLoop(pts:Array<LoweredPoint2D>):Bool {
    if (pts.length < 3) return false;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      if (dx * dx + dy * dy <= 1e-18) return false;
    }
    return Math.abs(signedArea2D(pts)) > 1e-12;
  }

  static function pointInsideLoop2D(px:Float, py:Float, loop:Array<LoweredPoint2D>):Bool {
    var inside = false;
    final n = loop.length;
    var j = n - 1;
    for (i in 0...n) {
      final xi = loop[i].x;
      final yi = loop[i].y;
      final xj = loop[j].x;
      final yj = loop[j].y;
      if (((yi > py) != (yj > py)) && (px < (xj - xi) * (py - yi) / (yj - yi) + xi)) {
        inside = !inside;
      }
      j = i;
    }
    return inside;
  }

  static function cloneBoxMeta(meta:LoweredBoxMeta):LoweredBoxMeta {
    final copied = new Map<String, Array<LoweredFaceHole>>();
    for (k => list in meta.faceHoles) copied.set(k, list.copy());
    return {
      xmin: meta.xmin,
      xmax: meta.xmax,
      ymin: meta.ymin,
      ymax: meta.ymax,
      zmin: meta.zmin,
      zmax: meta.zmax,
      faceHoles: copied
    };
  }

  static function alignStart(size:Float, align:String):Null<Float> {
    return switch align {
      case "min": 0.0;
      case "centre": -size * 0.5;
      case "max": -size;
      default: null;
    };
  }

  static function normalizeVector(values:Array<Float>):Null<Vector>
    return HxonPartGraph.normalizeVector(values);

  static function snapCardinalAxis(v:Vector):Null<Vector> {
    if (Math.abs(v.x) > 1.0 - 1e-9 && Math.abs(v.y) < 1e-9 && Math.abs(v.z) < 1e-9)
      return new Vector(v.x > 0.0 ? 1.0 : -1.0, 0.0, 0.0);
    if (Math.abs(v.y) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.z) < 1e-9)
      return new Vector(0.0, v.y > 0.0 ? 1.0 : -1.0, 0.0);
    if (Math.abs(v.z) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.y) < 1e-9)
      return new Vector(0.0, 0.0, v.z > 0.0 ? 1.0 : -1.0);
    return null;
  }

  static function cardinalFaceKey(n:Vector):String {
    if (n.x > 0.5) return "+x";
    if (n.x < -0.5) return "-x";
    if (n.y > 0.5) return "+y";
    if (n.y < -0.5) return "-y";
    if (n.z > 0.5) return "+z";
    return "-z";
  }

  static function featureIndex<T>(root:Array<T>, bodies:Array<HxonPartBody>,
      children:HxonPartBody->Array<T>, header:T->BlockHeader):Map<String, T>
    return HxonPartGraph.featureIndex(root, bodies, children, header);

  static function headerPath(header:BlockHeader):String return HxonPartGraph.headerPath(header);
}
