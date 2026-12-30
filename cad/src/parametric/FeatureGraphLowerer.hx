package materia.cad.parametric;

import materia.cad.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
import materia.cad.ir.FeatureGraphLowerer.LoweredProfileNames;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.HxonLowererValues;
import materia.cad.ir.HxonLowererValues.HxonLoweredPath3D;
import materia.cad.modeling.Plane;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.FeatureGraphCheckpoints.CheckpointOptions;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.RibFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.ProfileCurve;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SolvedSketch;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Units;
import std.schema.HxonDocument;

/** Pre-solved constrained sketch profile supplied during live drag fast previews. */
typedef SolvedSketchProfile = materia.cad.ir.FeatureGraphLowerer.SolvedSketchProfile;

private typedef SampledCurves = {
  points:Array<LoweredPoint2D>,
  curves:Array<String>
}

/**
 * CadKit bridge over Layer-1 `materia.cad.ir.FeatureGraphLowerer`: validates `.part.hxon` sources against
 * `DocumentHxonSchema` and turns solved sketches into profiles, while `materia.cad.ir` does the pure-data lowering and
 * `FeatureGraphCheckpoints` the part of it that needs exact solids.
 */
class FeatureGraphLowerer {
  /** Facets per circle where the document itself makes facets, as in the web of a rib. */
  internal static inline final EXACT_SEGMENTS = 64;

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
        switch materia.cad.ir.FeatureGraphLowerer.tryLowerSource(source, null, solvedProfiles, targetOutputId,
          importedMeshesBySha, allBodies) {
          case Ok(lowered) if (lowered != null): Ok(lowered);
          default: Err(schemaErr);
        }
    };
  }

  /**
   * Lower a `.part.hxon` source string into `FeatureGraph` IR for a preview, with arcs as short edges. Sketches on a
   * face are solved on the exact solid before them.
   */
  public static function tryLowerSourceForPreview(source:String,
      ?options:CheckpointOptions):Result<Null<LoweredFeatureGraph>, String> {
    final allBodies = options?.allBodies ?? false;
    final pure = try tryLowerSource(source, null, null, options?.importedMeshes, allBodies);
    if (pure != null || !source.contains("constrained")) return Ok(pure);
    final hxon = try DocumentHxonSchema.open(source, Units.metricMm());
    final checkpoints = FeatureGraphCheckpoints.lower(hxon.binding, options);
    defer checkpoints.close();
    return Ok(tryLowerDocument(hxon, checkpoints.solvedSketches, null, options?.importedMeshes, allBodies)
      ?? checkpoints.graph);
  }

  /** Attempt to lower an already-bound `HxonDocument<HxonPart>` into `FeatureGraph` IR. */
  public static function tryLowerDocument(hxon:HxonDocument<HxonPart>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      allBodies:Bool = false):Null<LoweredFeatureGraph> {
    return materia.cad.ir.FeatureGraphLowerer.tryLowerParsedDocument(hxon.document, null, solvedProfiles,
      targetOutputId, importedMeshesBySha, allBodies);
  }

  /**
   * Sample every active `ConstrainedSketchFeature` in an evaluated `DocumentHxon` into a
   * `Map<blockId, SolvedSketchProfile>` so `tryLowerDocument` lowers constrained-sketch parts
   * consistently across both desktop live-drag preview and headless `cad.inspect` (`fast_preview`).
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
    return profileFromSolved(feature.sketch(), solved, feature.workplane(), {
      supportId: supportId,
      arcSegments: arcSegments
    });
  }

  internal static function loweredPlane(plane:Plane):LoweredPlane3D {
    return LoweredPlane3D.fromOriginXNormal({x: plane.origin.x, y: plane.origin.y, z: plane.origin.z},
      {x: plane.xDirection.x, y: plane.xDirection.y, z: plane.xDirection.z},
      {x: plane.normal.x, y: plane.normal.y, z: plane.normal.z});
  }

  /** The one region of a solved sketch as loops of points, with the names it has as block `blockId`. */
  internal static function profileFromSolved(authored:ConstrainedSketch, solved:SolvedSketch, wp:Plane, options:{
    ?supportId:String,
    ?blockId:String,
    ?arcSegments:Int
  }):Null<SolvedSketchProfile> {
    final arcSegments = options.arcSegments ?? 32;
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
      final outer = sampleProfileLoop(region.outer(), arcSegments, true);
      if (outer == null) return null;
      final holes = [for (curves in region.holes()) {
        final hole = sampleProfileLoop(curves, arcSegments, false);
        if (hole == null) return null;
        hole;
      }];
      final straight = region.outer().length == outer.points.length;
      return {
        profile: {
          plane: loweredPlane(wp),
          shapeKind: "",
          isRectangle: false,
          isCircle: false,
          width: 0.0,
          height: 0.0,
          radius: 0.0,
          outer: outer.points,
          holes: [for (hole in holes) hole.points],
          outerEdgeIds: straight ? [for (curve in outer.curves) "sketch:" + curve] : null,
          names: LoweredProfileNames.of(options.blockId, region.id, outer.points,
            [for (curve in outer.curves) "e." + curve],
            [for (hole in holes) [for (curve in hole.curves) "e." + curve]])
        },
        supportId: options.supportId
      };
    } catch (_:Exception) {
      return null;
    }
  }

  /** An open path of a solved sketch, with its curves as block `blockId`. */
  internal static function pathFromSolved(authored:ConstrainedSketch, solved:SolvedSketch, wp:Plane,
      blockId:String):HxonLoweredPath3D {
    final curves = SketchProfile.openPathCurves(authored, solved);
    final sampled = sampleCurves(curves, EXACT_SEGMENTS);
    final end = curves[curves.length - 1].end;
    sampled.points.push({x: end.x, y: end.y});
    final plane = loweredPlane(wp);
    return {
      plane: plane,
      points2d: sampled.points,
      points: [for (point in sampled.points) HxonLowererValues.onPlane(plane, point)],
      closed: false,
      curves: ["hxon-" + blockId].concat([for (curve in sampled.curves) "e." + curve]),
      web: RibFeature.openPathPoints(authored, solved)
    };
  }

  /** The corners of a loop and the curve each edge after them lies on, or null when the loop is not simple. */
  static function sampleProfileLoop(curves:ReadonlyArray<ProfileCurve>, arcSegments:Int,
      counterclockwise:Bool):Null<SampledCurves> {
    final sampled = sampleCurves(curves, arcSegments);
    if (!materia.cad.ir.FeatureGraphLowerer.isValidSimpleLoop(sampled.points)) return null;
    final turned = (FeatureGraphProgram.signedArea2D(sampled.points) > 0.0) != counterclockwise;
    return {
      points: FeatureGraphProgram.normalizeLoopWinding(sampled.points, counterclockwise),
      curves: turned ? LoweredProfileNames.reversed(sampled.curves) : sampled.curves
    };
  }

  /** Points along `curves`, without the end of the last, and the curve the edge after each lies on. */
  internal static function sampleCurves(curves:ReadonlyArray<ProfileCurve>, arcSegments:Int):SampledCurves {
    final points:Array<LoweredPoint2D> = [];
    final names:Array<String> = [];
    function add(curve:ProfileCurve, x:Float, y:Float):Void {
      points.push({x: x, y: y});
      names.push(curve.entityId);
    }
    final segs = arcSegments < 8 ? 8 : arcSegments;
    for (curve in curves) {
      if (curve.through != null) {
        final through = curve.through;
        for (i in 0...(through.length - 1)) add(curve, through[i].x, through[i].y);
      } else if (curve.center != null) {
        final c = curve.center;
        final steps = Math.max(4, Math.ceil(Math.abs(curve.sweep) / (2.0 * Math.PI) * segs)).toInt();
        for (i in 0...steps) {
          final angle = curve.startAngle + curve.sweep * (i / steps);
          add(curve, c.x + curve.radius * Math.cos(angle), c.y + curve.radius * Math.sin(angle));
        }
      } else {
        add(curve, curve.start.x, curve.start.y);
      }
    }
    return {points: points, curves: names};
  }
}
