package cadkit.parametric;

import cadkit.ir.FeatureGraphLowerer.LoweredFeatureGraph;
import cadkit.ir.FeatureGraphLowerer.LoweredPlane3D;
import cadkit.ir.FeatureGraphLowerer.LoweredPoint2D;
import cadkit.ir.FeatureGraphProgram;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ProfileCurve;
import cadkit.sketch.SketchProfile;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Units;
import std.schema.HxonDocument;

/** Pre-solved constrained sketch profile supplied during live drag fast previews. */
typedef SolvedSketchProfile = cadkit.ir.FeatureGraphLowerer.SolvedSketchProfile;

/**
 * CadKit bridge over Layer-1 `cadkit.ir.FeatureGraphLowerer`: validates `.part.hxon` sources
 * against `DocumentHxonSchema` and samples OCCT-solved `ConstrainedSketchFeature` profiles for
 * Manifold live-drag fast previews while delegating all pure-data lowering to `componentkit`.
 */
class FeatureGraphLowerer {
  /** Parse a `.part.hxon` source string with `DocumentHxonSchema` and attempt to lower it into
      `FeatureGraph` IR. Returns `Ok(null)` when the document requires full `DocumentHxon` B-Rep. */
  public static function tryLowerSource(source:String, ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>):Result<Null<LoweredFeatureGraph>, String> {
    return switch DocumentHxonSchema.open(source, Units.metricMm()) {
      case Ok(hxon):
        Ok(tryLowerDocument(hxon, solvedProfiles, targetOutputId, importedMeshesBySha));
      case Err(schemaErr):
        switch cadkit.ir.FeatureGraphLowerer.tryLowerSource(source, null, solvedProfiles, targetOutputId,
          importedMeshesBySha) {
          case Ok(lowered) if (lowered != null): Ok(lowered);
          default: Err(schemaErr);
        }
    };
  }

  /**
   * Lower a `.part.hxon` source string into `FeatureGraph` IR, automatically solving any
   * `constrained` sketches via a short-lived `DocumentHxon` only when pure-data lowering returns
   * `Ok(null)` and the source contains a `constrained` block (zero OCCT overhead for primitive
   * parts, deterministic `defer doc.close()` cleanup when constrained sketches are present).
   */
  public static function tryLowerSourceWithSolvedSketches(source:String, ?targetOutputId:String,
      arcSegments:Int = 32, ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      ?assetStore:AssetStore):Result<Null<LoweredFeatureGraph>, String> {
    final pure = try tryLowerSource(source, null, targetOutputId, importedMeshesBySha);
    if (pure != null) return Ok(pure);
    if (!source.contains("constrained")) return Ok(null);
    return switch DocumentHxon.parse(source, null, null, null, null, assetStore) {
      case Ok(doc):
        defer doc.close();
        final solvedProfiles = solvedProfilesFromDocument(doc, arcSegments);
        var hasAny = false;
        for (_ in solvedProfiles) {
          hasAny = true;
          break;
        }
        if (!hasAny) return Ok(null);
        Ok(tryLowerDocument(doc.hxon, solvedProfiles, targetOutputId, importedMeshesBySha));
      case Err(_):
        Ok(null);
    };
  }

  /** Attempt to lower an already-bound `HxonDocument<HxonPart>` into `FeatureGraph` IR. */
  public static function tryLowerDocument(hxon:HxonDocument<HxonPart>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>):Null<LoweredFeatureGraph> {
    return cadkit.ir.FeatureGraphLowerer.tryLowerParsedDocument(hxon.document, null, solvedProfiles,
      targetOutputId, importedMeshesBySha);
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
    final authored = feature.sketch();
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
      final wp = feature.workplane();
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
