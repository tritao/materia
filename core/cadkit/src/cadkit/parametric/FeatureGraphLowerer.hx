package cadkit.parametric;

import cadkit.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import cadkit.ir.FeatureGraphLowerer.LoweredPlane3D;
import cadkit.ir.FeatureGraphLowerer.LoweredPoint2D;
import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.modeling.Plane;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.DocumentHxonSchema.HxonPartConstrained;
import cadkit.parametric.DocumentHxonSchema.HxonPartDatumPlane;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.ProfileCurve;
import cadkit.sketch.SketchProfile;
import cadkit.sketch.SketchSolver;
import cadkit.sketch.SolvedSketch;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Units;
import std.schema.HxonDocument;
import std.schema.HxonPath;

/** Pre-solved constrained sketch profile supplied during live drag fast previews. */
typedef SolvedSketchProfile = cadkit.ir.FeatureGraphLowerer.SolvedSketchProfile;

/**
 * CadKit bridge over Layer-1 `cadkit.ir.FeatureGraphLowerer`: validates `.part.hxon` sources
 * against `DocumentHxonSchema` and solves `ConstrainedSketchFeature` profiles for both exact OCCT
 * batch execution and Manifold live-drag fast previews while delegating pure-data lowering to
 * `cadkit.ir`.
 */
class FeatureGraphLowerer {
  /** Parse a `.part.hxon` source string with `DocumentHxonSchema` and attempt to lower it into
      `FeatureGraph` IR. Returns `Ok(null)` when the document requires full `DocumentHxon` B-Rep.
      The result leaves out bodies the part does not export, unless `allBodies`. */
  public static function tryLowerSource(source:String, ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String, ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      allBodies:Bool = false):Result<Null<LoweredFeatureGraph>, String> {
    return switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(hxon):
        Ok(tryLowerDocument(hxon, solvedProfiles, targetOutputId, importedMeshesBySha, allBodies));
      case Err(schemaErr):
        switch cadkit.ir.FeatureGraphLowerer.tryLowerSource(source, null, solvedProfiles, targetOutputId,
          importedMeshesBySha, allBodies) {
          case Ok(lowered) if (lowered != null): Ok(lowered);
          default: Err(schemaErr);
        }
    };
  }

  /**
   * Lower a `.part.hxon` source string into `FeatureGraph` IR for exact OCCT batch compilation,
   * directly solving standalone line-only `constrained` 2D sketches via `SketchSolver` (zero
   * `DocumentHxon` / OCCT overhead, 100% mathematically exact planar polygon profiles). Sketches
   * containing curved entities (`arc`/`circle`/`ellipse`/`spline`/`conic`), face `support`, or
   * `projectEdge` return `Ok(null)` so OCCT retains exact analytic surfaces and persistent naming.
   */
  public static function tryLowerSourceWithSolvedSketchesExact(source:String, ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      allBodies:Bool = false):Result<Null<LoweredFeatureGraph>, String> {
    final pure = try tryLowerSource(source, null, targetOutputId, importedMeshesBySha, allBodies);
    if (pure != null) return Ok(pure);
    if (!source.contains("constrained")) return Ok(null);
    return switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(hxon):
        final solvedProfiles = solveStandaloneConstrainedProfiles(hxon, true, 32);
        if (!hasAnyProfile(solvedProfiles)) return Ok(null);
        Ok(tryLowerDocument(hxon, solvedProfiles, targetOutputId, importedMeshesBySha, allBodies));
      case Err(_):
        Ok(null);
    };
  }

  /**
   * Lower a `.part.hxon` source string into `FeatureGraph` IR, automatically solving any
   * `constrained` sketches via standalone `SketchSolver` first (zero OCCT overhead for standalone
   * sketches) and falling back to a short-lived `DocumentHxon` only when face-attached `support`
   * or `projectEdge` sketches require OCCT face/edge resolution.
   */
  public static function tryLowerSourceWithSolvedSketches(source:String, ?targetOutputId:String,
      arcSegments:Int = 32, ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      ?assetStore:AssetStore, allBodies:Bool = false):Result<Null<LoweredFeatureGraph>, String> {
    final pure = try tryLowerSource(source, null, targetOutputId, importedMeshesBySha, allBodies);
    if (pure != null) return Ok(pure);
    if (!source.contains("constrained")) return Ok(null);
    if (DocumentHxonSchema.open(source, Units.metricMm()) is Ok(hxon)) {
      final standalone = solveStandaloneConstrainedProfiles(hxon, false, arcSegments);
      if (hasAnyProfile(standalone)) {
        final lowered = tryLowerDocument(hxon, standalone, targetOutputId, importedMeshesBySha, allBodies);
        if (lowered != null) return Ok(lowered);
      }
    }
    return switch DocumentHxon.parse(source, null, null, null, null, assetStore) {
      case Ok(doc):
        defer doc.close();
        final solvedProfiles = solvedProfilesFromDocument(doc, arcSegments);
        if (!hasAnyProfile(solvedProfiles)) return Ok(null);
        Ok(tryLowerDocument(doc.hxon, solvedProfiles, targetOutputId, importedMeshesBySha, allBodies));
      case Err(_):
        Ok(null);
    };
  }

  /** Attempt to lower an already-bound `HxonDocument<HxonPart>` into `FeatureGraph` IR. */
  public static function tryLowerDocument(hxon:HxonDocument<HxonPart>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      allBodies:Bool = false):Null<LoweredFeatureGraph> {
    return cadkit.ir.FeatureGraphLowerer.tryLowerParsedDocument(hxon.document, null, solvedProfiles,
      targetOutputId, importedMeshesBySha, allBodies);
  }

  /**
   * Sample every active `ConstrainedSketchFeature` in an evaluated `DocumentHxon` into a
   * `Map<blockId, SolvedSketchProfile>` so `tryLowerDocument` lowers constrained-sketch parts
   * consistently across both desktop live-drag preview and headless `cad.check_fast_preview`.
   */
  public static function solvedProfilesFromDocument(doc:DocumentHxon,
      arcSegments:Int = 32):Map<String, SolvedSketchProfile> {
    final profiles = Map<String, SolvedSketchProfile>();
    if (doc.hxon.document.roots.length == 0) return profiles;
    final idByFeature = Map<Int, String>();
    final constrainedBlocks:Array<{id:String, feat:ConstrainedSketchFeature}> = [];
    function visit(block:Block):Void {
      final id = block.id;
      if (id != null) {
        final feat = doc.featureByBlockId(id);
        if (feat != null) {
          idByFeature.set(feat.id.toInt(), id);
          if (block.kind == "constrained" && feat.active) {
            final sketch = feat as? ConstrainedSketchFeature;
            if (sketch != null) constrainedBlocks.push({id: id, feat: sketch});
          }
        }
      }
      for (child in block.children) visit(child);
    }
    visit(doc.hxon.document.roots[0]);
    for (entry in constrainedBlocks) {
      final sup = entry.feat.support;
      final supportId = sup == null ? null : idByFeature.get(sup.id.toInt());
      final lowered = profileFromSolvedSketch(entry.feat, supportId, arcSegments);
      if (lowered != null) profiles.set(entry.id, lowered);
    }
    return profiles;
  }

  /** Sample an already-solved `ConstrainedSketchFeature` (lines, arcs, circles, inner cutouts) into
      a pure-data 2D polygonal `SolvedSketchProfile` suitable for Manifold fast-preview lowering. */
  public static function profileFromSolvedSketch(feature:ConstrainedSketchFeature, ?supportId:String,
      arcSegments:Int = 32):Null<SolvedSketchProfile> {
    if (feature.openPath) return null;
    final solved = feature.solvedSketch();
    if (solved == null) return null;
    return profileFromSolved(feature.sketch(), solved, feature.workplane(), supportId, arcSegments);
  }

  static function hasAnyProfile(profiles:Map<String, SolvedSketchProfile>):Bool {
    for (_ in profiles) return true;
    return false;
  }

  static function solveStandaloneConstrainedProfiles(hxon:HxonDocument<HxonPart>, exactLinesOnly:Bool,
      arcSegments:Int):Map<String, SolvedSketchProfile> {
    final profiles = Map<String, SolvedSketchProfile>();
    final part = hxon.value;
    if (part.length_unit != "mm" || hxon.document.roots.length == 0) return profiles;

    final datumDefsById = Map<String, HxonPartDatumPlane>();
    final datumDefsByPath = Map<String, HxonPartDatumPlane>();
    function registerDatum(dp:HxonPartDatumPlane):Void {
      datumDefsByPath.set(HxonPartGraph.headerPath(dp.header), dp);
      final id = dp.header.id;
      if (id != null) datumDefsById.set(id, dp);
    }
    for (dp in part.datumPlane) registerDatum(dp);
    for (body in part.body) {
      if (!body.active) continue;
      for (dp in body.datumPlane) registerDatum(dp);
    }

    final resolvedDatums = Map<String, Plane>();
    final visitingDatums = Map<String, Bool>();
    var resolveDatum:(String, String) -> Null<Plane> = (_, _) -> null;
    resolveDatum = function(key:String, _owner:String):Null<Plane> {
      final hit = resolvedDatums.get(key);
      if (hit != null) return hit;
      final def = datumDefsById.get(key) ?? datumDefsByPath.get(key);
      if (def == null || !def.active || def.support != null) return null;
      final dpPath = HxonPartGraph.headerPath(def.header);
      if (visitingDatums.exists(dpPath)) return null;
      visitingDatums.set(dpPath, true);
      final plane = HxonPartGraph.resolveDatumPlane(def, 1.0, resolveDatum, null);
      visitingDatums.remove(dpPath);
      if (plane == null) return null;
      resolvedDatums.set(dpPath, plane);
      final id = def.header.id;
      if (id != null) resolvedDatums.set(id, plane);
      return plane;
    };

    final blocksByPath = Map<String, Block>();
    final blocksById = Map<String, Block>();
    function indexBlocks(block:Block):Void {
      if (block.kind == "constrained") {
        blocksByPath.set(HxonPath.blockPath(block), block);
        final bid = block.id;
        if (bid != null) blocksById.set(bid, block);
      }
      for (child in block.children) indexBlocks(child);
    }
    indexBlocks(hxon.document.roots[0]);

    final items:Array<HxonPartConstrained> = [];
    for (c in part.constrained) {
      if (c.active) items.push(c);
    }
    for (body in part.body) {
      if (!body.active) continue;
      for (c in body.constrained) {
        if (c.active) items.push(c);
      }
    }

    for (data in items) {
      if (data.open_path || data.support != null || data.projectEdge.length > 0) continue;
      if (hasUnsupportedCurveEntities(data, exactLinesOnly)) continue;

      final plane = if (data.datum_plane != null) {
        final dp = resolveDatum(data.datum_plane, "constrained datum_plane");
        dp == null ? null : HxonPartGraph.offsetPlane(dp, data.x.value, data.y.value, data.z.value);
      } else {
        HxonPartGraph.basePlane(data.plane, data.x.value, data.y.value, data.z.value);
      };
      if (plane == null) continue;

      final path = HxonPartGraph.headerPath(data.header);
      final id = data.header.id;
      final node = (id != null ? blocksById.get(id) : null) ?? blocksByPath.get(path);
      try {
        final feat = HxonSketch.build(data, plane, "mm", [], null, node);
        final authored = feat.sketch();
        if (SketchSolver.trySolve(authored, null, null, false) is Ok(solved)) {
          final lowered = profileFromSolved(authored, solved, plane, null, arcSegments);
          if (lowered != null) {
            profiles.set(path, lowered);
            if (id != null) profiles.set(id, lowered);
          }
        }
      } catch (_:Exception) {
        // Standalone sketch solve failed; leave unpopulated so caller falls back to DocumentHxon.
      }
    }
    return profiles;
  }

  static function hasUnsupportedCurveEntities(data:HxonPartConstrained, exactLinesOnly:Bool):Bool {
    for (e in data.ellipse) {
      if (!e.construction) return true;
    }
    for (e in data.ellipseArc) {
      if (!e.construction) return true;
    }
    for (e in data.spline) {
      if (!e.construction) return true;
    }
    for (e in data.conic) {
      if (!e.construction) return true;
    }
    if (exactLinesOnly) {
      for (a in data.arc) {
        if (!a.construction) return true;
      }
      for (c in data.circle) {
        if (!c.construction) return true;
      }
    }
    return false;
  }

  static function profileFromSolved(authored:ConstrainedSketch, solved:SolvedSketch, wp:Plane,
      supportId:Null<String>, arcSegments:Int):Null<SolvedSketchProfile> {
    for (e in authored.viewEntities()) {
      if (!e.construction && (e.kind == "ellipse" || e.kind == "ellipseArc" || e.kind == "spline"
        || e.kind == "conic")) {
        return null;
      }
    }
    try {
      final geom = SketchProfile.geometry(authored, solved);
      final regions = geom.regions();
      if (regions.length != 1) return null;
      final region = regions[0];
      final outerRaw = sampleProfileLoop(region.outer(), arcSegments);
      if (!cadkit.ir.FeatureGraphLowerer.isValidSimpleLoop(outerRaw)) return null;
      final wasCw = FeatureGraphProgram.signedArea2D(outerRaw) < 0.0;
      final outer = FeatureGraphProgram.normalizeLoopWinding(outerRaw, true);
      final rawEdgeIds:Null<Array<String>> = if (region.outer().length == outerRaw.length) {
        final ids = [for (c in region.outer()) "sketch:" + c.entityId];
        if (wasCw) {
          final rev:Array<String> = [];
          var idx = ids.length - 1;
          while (idx >= 0) {
            final orig = idx == 0 ? (ids.length - 1) : (idx - 1);
            rev.push(ids[orig]);
            idx--;
          }
          rev;
        } else {
          ids;
        }
      } else {
        null;
      };
      final holes:Array<Array<LoweredPoint2D>> = [];
      for (holeCurves in region.holes()) {
        final raw = sampleProfileLoop(holeCurves, arcSegments);
        if (!cadkit.ir.FeatureGraphLowerer.isValidSimpleLoop(raw)) return null;
        holes.push(FeatureGraphProgram.normalizeLoopWinding(raw, false));
      }
      final plane = LoweredPlane3D.fromOriginXNormal({x: wp.origin.x, y: wp.origin.y, z: wp.origin.z},
        {x: wp.xDirection.x, y: wp.xDirection.y, z: wp.xDirection.z},
        {x: wp.normal.x, y: wp.normal.y, z: wp.normal.z});
      return {
        profile: {
          plane: plane,
          shapeKind: "",
          isRectangle: false,
          isCircle: false,
          width: 0.0,
          height: 0.0,
          radius: 0.0,
          outer: outer,
          holes: holes,
          outerEdgeIds: rawEdgeIds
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
}
