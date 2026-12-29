package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.Box3;
import materia.casting.BoxAlgebra;
import materia.casting.CastingRegion;
import materia.casting.CastingRegion.CastingRegionCodec;
import materia.casting.CastingFeature.CastingGeometrySolids;
import materia.casting.CastingFeature.CastingGeometrySolid;
import materia.tooling.casting.CastingMoldKernel.CastingRegionMoments;
import materia.tooling.ToolingCodec;
import materia.tooling.panel.PanelCodec;
import materia.tooling.casting.CastingMoldPlan.MoldVolume;
import materia.tooling.casting.CastingMoldPlan.MoldPartMaterial;
import materia.tooling.casting.CastingMoldPlan.MoldVolumeProfile;
import materia.tooling.casting.CastingMoldPlan.MoldVolumeCut;
import materia.tooling.casting.CastingMoldPlan.MoldBox;

/** Exact planning queries. Orthogonal expressions retain the shared box algebra;
 * other expressions require the application's exact kernel. Stock bounds never
 * enter material moments or interior-overlap decisions.
 */
class MoldRegions {
  public static function feature(document:materia.tooling.ToolingDocument, id:String):CastingRegion {
    final found = materia.casting.CastingCavities.derive(document.input.envelope,
      document.input.features).filter(cavity -> cavity.featureId == id);
    if (found.length != 1) throw "Unknown tooling feature: " + id;
    // The authoritative cavity already knows whether its planar fragments
    // form exact boxes, including clipping vertices on collinear edges.
    if (materia.casting.CastingCavities.supportsBoxes(found[0])) {
      return moved(CastingRegion.Union([for (piece in materia.casting.CastingCavities.boxes(found[0])) box(piece)]),
        document.setup.sourceToMold);
    }
    return moved(materia.casting.CastingCavities.region(found[0]), document.setup.sourceToMold);
  }

  /** Full source steel envelope, including protected bores during the pour.
   * Stock bounds never replace cylindrical or catalogue retention geometry.
   */
  public static function insert(document:materia.tooling.ToolingDocument, id:String):CastingRegion {
    final matches = document.input.inserts.filter(insert -> insert.id == id);
    if (matches.length != 1) throw "Expected one source insert: " + id;
    final source = matches[0];
    return Placed({
      solid: Insert(materia.casting.InsertSpec.InsertBodyCodec.copy(source.body)),
      pose: F.compose(document.setup.sourceToMold, source.pose)
    });
  }

  public static function envelope(document:materia.tooling.ToolingDocument):CastingRegion return moved(materia.casting.CastingCavities
    .envelopeRegion(document.input.envelope),
    document.setup.sourceToMold);

  /** Single finished tooling expression from the same operation profiles used
   * by panel CAD, drawings and CAM. Exact cuts are never replaced by bounds.
   */
  public static function tooling(volume:CastingMoldPlan.MoldVolume):CastingRegion {
    final v = MoldVolumeRecords.copy(volume);
    final terms = [for (piece in v.pieces) box(piece)].concat(v.regions);
    for (part in v.profiles) terms.push(CastingRegion.Difference(profile(part), part.subtract));
    final body = CastingRegion.Union(terms);
    return CastingRegion.Difference(body,
      [for (cut in v.cuts) CastingRegion.Placed({
        solid: CastingGeometrySolid.Prism(materia.tooling.panel.PanelContours.operation(cut.operation),
          cut.operation.depth),
        pose: cut.pose
      })]);
  }

  public static function profile(part:CastingMoldPlan.MoldVolumeProfile):CastingRegion return CastingRegion.Placed({
    solid: CastingGeometrySolid.Prism(part.contour, part.depth),
    pose: part.pose
  });

  public static function section(contours:Array<materia.casting.CastingSection.CastingSectionContour>,
      pose:AssemblyFrame,
      depth:Float):CastingRegion {
    function prism(contour:Array<materia.casting.CastingProfile.CastingSegment>):CastingRegion return Placed({
      solid: Prism(contour, depth),
      pose: pose
    });
    final pieces:Array<CastingRegion> = [];
    for (outer in contours) {
      if (outer.depth % 2 == 0) {
        final holes:Array<CastingRegion> = [];
        for (hole in contours) {
          if (hole.depth == outer.depth + 1
            && materia.casting.CastingProfileGeometry.inside(outer.contour,
            hole.contour[0].start.x,
            hole.contour[0].start.y)) {
            holes.push(prism(hole.contour));
          }
        }
        pieces.push(Difference(prism(outer.contour), holes));
      }
    }
    return Union(pieces);
  }

  public static function moved(region:CastingRegion, pose:AssemblyFrame):CastingRegion return switch region {
    case Placed(geometry):
      CastingRegion.Placed({solid: geometry.solid, pose: F.compose(pose, geometry.pose)});
    case Drafted(id, opening, frame, depth, degrees):
      CastingRegion.Drafted(id, opening, F.compose(pose, frame), depth, degrees);
    case Union(children):
      CastingRegion.Union([for (child in children) moved(child, pose)]);
    case Intersection(children):
      CastingRegion.Intersection([for (child in children) moved(child, pose)]);
    case Difference(body, cuts):
      CastingRegion.Difference(moved(body, pose), [for (cut in cuts) moved(cut, pose)]);
  };

  public static function box(value:Box3):CastingRegion return CastingRegion.Placed({
    solid: CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(value.width, value.depth, value.height)),
    pose: F.translation(value.x + value.width / 2, value.y + value.depth / 2, value.z)
  });

  public static function boxes(region:CastingRegion):Null<Array<Box3>> return orthogonal(CastingRegionCodec.copy(region));

  public static function exactBounds(region:CastingRegion, id:String):Box3 {
    final pieces = boxes(region);
    if (pieces == null) {
      if (CastingMoldPlanner.geometry == null) throw "Exact manufacturing bounds kernel required: " + id;
      return CastingMoldPlanner.geometry.bounds(region, id);
    }
    if (pieces.length == 0) throw "Empty tooling manufacturing volume: " + id;
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (piece in pieces) {
      final a = [piece.x, piece.y, piece.z];
      final b = [piece.x + piece.width, piece.y + piece.depth, piece.z + piece.height];
      for (axis in 0...3) {
        low[axis] = Math.min(low[axis], a[axis]);
        high[axis] = Math.max(high[axis], b[axis]);
      }
    }
    return {x: low[0],
      y: low[1], z: low[2], width: high[0] - low[0], depth: high[1] - low[1], height: high[2] - low[2]};
  }

  public static function moments(region:CastingRegion, affectedId:String):CastingRegionMoments {
    final normalized = CastingRegionCodec.copy(region);
    final pieces = orthogonal(normalized);
    if (pieces != null) {
      var volume = 0.0;
      var x = 0.0;
      var y = 0.0;
      var z = 0.0;
      for (piece in pieces) {
        final v = piece.width * piece.depth * piece.height;
        volume += v;
        x += v * (piece.x + piece.width / 2);
        y += v * (piece.y + piece.depth / 2);
        z += v * (piece.z + piece.height / 2);
      }
      return {volumeMm3: volume, firstMomentMm4: {x: x, y: y, z: z}};
    }
    final kernel = CastingMoldPlanner.geometry;
    if (kernel == null) throw "Exact tooling geometry kernel required: " + affectedId;
    try {
      final result = kernel.moments(normalized);
      final first = result.firstMomentMm4;
      for (value in [result.volumeMm3,
        first.x, first.y, first.z]) {
        if (!Math.isFinite(value)) throw "Nonfinite region moments";
      }
      if (result.volumeMm3 < 0 || (result.volumeMm3 == 0
        && (first.x != 0 || first.y != 0 || first.z != 0))) {
        throw "Invalid empty/material region moments";
      }
      return result;
    } catch (error:Exception) {
      throw "Tooling geometry " + affectedId + ": " + '$error';
    }
  }

  public static function volume(region:CastingRegion,
      affectedId:String):Float return moments(region, affectedId).volumeMm3;

  public static function overlaps(a:CastingRegion, b:CastingRegion, toleranceMm3:Float, affectedId:String):Bool {
    if (!Math.isFinite(toleranceMm3) || toleranceMm3 < 0) throw "Invalid tooling contact tolerance";
    return volume(CastingRegion.Intersection([a, b]), affectedId) > toleranceMm3;
  }

  static function orthogonal(region:CastingRegion):Null<Array<Box3>> return switch region {
    case Placed(geometry):
      var candidate = geometry;
      if (geometry.solid is Prism(profile, height)) {
        final bounds = materia.casting.CastingProfileGeometry.bounds(profile);
        if (profile.length != 4 || profile.any(segment -> segment.center != null
          || (segment.start.x != bounds.x && segment.start.x != bounds.x + bounds.width)
          || (segment.start.y != bounds.y && segment.start.y != bounds.y + bounds.height))) {
          return null;
        }
        candidate = {
          solid: CastingGeometrySolid.Cut(materia.casting.CastingSolid.Box(bounds.width, bounds.height, height)),
          pose: F.compose(geometry.pose, F.translation(bounds.x + bounds.width / 2, bounds.y + bounds.height / 2, 0))
        };
      }
      if (!CastingGeometrySolids.isBox(candidate.solid)) return null;
      try {
        return [materia.casting.CastingBounds.box(candidate)];
      } catch (error:Exception) {
        if ('$error' != "Non-axis-aligned casting box") throw error;
        return null;
      }
    case Drafted(_, _, _, _, _):
      null;
    case Union(children):
      var all:Array<Box3> = [];
      for (child in children) {
        final next = orthogonal(child);
        if (next == null) return null;
        all = all.concat(next);
      }
      BoxAlgebra.subtract(all, []);
    case Intersection(children):
      final initial = orthogonal(children[0]);
      if (initial == null) return null;
      var result:Array<Box3> = initial;
      for (index in 1...children.length) {
        final next = orthogonal(children[index]);
        if (next == null) return null;
        final intersections:Array<Box3> = [];
        for (a in result) {
          for (b in next) {
            final common = BoxAlgebra.intersection(a, b);
            if (common != null) intersections.push(common);
          }
        }
        result = BoxAlgebra.subtract(intersections, []);
      }
      result;
    case Difference(body, cuts):
      final source = orthogonal(body);
      var removed:Array<Box3> = [];
      if (source == null) return null;
      for (cut in cuts) {
        final next = orthogonal(cut);
        if (next == null) return null;
        removed = removed.concat(next);
      }
      BoxAlgebra.subtract(source, removed);
  };
}

class MoldVolumeRecords {
  /** Plain geometry records belong to the delivered fixture recipe, not a
   * separately versioned intermediate volume document. */
  static function raw(volume:MoldVolume):std.json.JsonObject {
    final text = ToolingCodec.canonical(volume);
    if (std.bytes.Bytes.ofString(text).length > 524288) throw "Mold volume exceeds limit";
    return materia.casting.CastingRecordCodec.parseJsonObject(text);
  }
  public static function copy(volume:MoldVolume):MoldVolume return read(raw(volume));
  public static function record(volume:MoldVolume):std.json.JsonObject return raw(copy(volume));
  public static function snapshot(raw:std.json.JsonValue):MoldVolume {
    final o = materia.casting.CastingRecordCodec.requireObject(raw, "mold volume");
    return read(o);
  }

  static function object(r:std.json.JsonObject, keys:Array<String>):Void {
    for (entry in r) {
      if (!keys.contains(entry.name)) throw "Unknown mold volume field: " + entry.name;
    }
    for (k in keys) {
      if (!r.has(k)) throw "Missing mold volume field: " + k;
    }
  }

  static function number(r:std.json.JsonObject, k:String):Float {
    final v = r.number(k);
    if (v == null || !Math.isFinite(v)
      || Math.abs(v) > 1000000) {
      throw "Invalid mold volume number";
    }
    return v;
  }

  static function text(r:std.json.JsonObject, k:String):String {
    final result = r.string(k);
    if (result == null) throw "Invalid mold volume text";
    PanelCodec.identifier(result);
    return result;
  }

  static function array(r:std.json.JsonObject, k:String, limit:Int):Array<std.json.JsonValue> {
    final result = r.array(k);
    if (result == null) throw "Invalid mold volume array";
    if (result.length > limit) throw "Mold volume count exceeded";
    return result;
  }

  static function boxes(raw:Array<std.json.JsonValue>):Array<MoldBox> {
    return [for (item in raw) {
      final b = materia.casting.CastingRecordCodec.requireObject(item, "mold volume");
      object(b, ["x", "y", "z", "width", "depth", "height"]);
      final box:MoldBox = {
        x: number(b, "x"),
        y: number(b, "y"),
        z: number(b, "z"),
        width: number(b, "width"),
        depth: number(b, "depth"),
        height: number(b, "height")
      };
      if (box.width <= 0 || box.depth <= 0 || box.height <= 0) throw "Invalid mold box dimensions";
      box;
    }];
  }

  static function frame(raw:std.json.JsonValue):AssemblyFrame {
    final obj = raw.asObject();
    if (obj == null) throw "Invalid mold volume object";
    object(obj, ["x", "y", "z", "qx", "qy", "qz", "qw"]);
    final pose:AssemblyFrame = AssemblyFrame(number(obj, "x"), number(obj, "y"),
      number(obj, "z"), number(obj, "qx"), number(obj, "qy"), number(obj, "qz"), number(obj, "qw"));
    materia.assembly.AssemblyCodec.validateFrame(pose);
    if (Math.abs(pose.qx * pose.qx + pose.qy * pose.qy + pose.qz * pose.qz + pose.qw * pose.qw - 1)
      > 1e-8) {
      throw "Mold profile needs unit frame";
    }
    return pose;
  }

  static function read(r:std.json.JsonObject):MoldVolume {
    object(r, ["id", "material", "pieces", "regions", "profiles", "cuts"]);
    final material:MoldPartMaterial = switch text(r, "material") {
      case "eps":
        EPSStock;
      case "steel":
        SteelStock;
      case "former":
        FormerStock;
      case "sealant":
        SealantStock;
      default:
        throw "Invalid mold volume material";
    };
    final pieces = boxes(array(r, "pieces", 2048));
    final profiles:Array<MoldVolumeProfile> = [];
    for (i in 0...pieces.length) {
      for (j in i + 1...pieces.length) {
        if (BoxAlgebra.intersection(pieces[i],
          pieces[j]) != null) {
          throw "Mold volume pieces overlap";
        }
      }
    }
    pieces.sort((a, b) -> {
      var compare = std.Comparison.compare(a.x, b.x);
      if (compare != 0) return compare;
      compare = std.Comparison.compare(a.y, b.y);
      if (compare != 0) return compare;
      compare = std.Comparison.compare(a.z, b.z);
      if (compare != 0) return compare;
      compare = std.Comparison.compare(a.width, b.width);
      if (compare != 0) return compare;
      compare = std.Comparison.compare(a.depth, b.depth);
      if (compare != 0) return compare;
      return std.Comparison.compare(a.height, b.height);
    });
    final cuts:Array<MoldVolumeCut> = [];
    final cutIds = Map<String, Bool>();
    for (rawCut in array(r, "cuts", 128)) {
      final c = materia.casting.CastingRecordCodec.requireObject(rawCut, "mold volume");
      object(c, ["operation", "pose"]);
      final rawOp = materia.casting.CastingRecordCodec.jsonField(c, "operation");
      final rawPose = materia.casting.CastingRecordCodec.jsonField(c, "pose");
      final operation = PanelCodec.operationSnapshot(rawOp ?? std.json.JsonValue.Null);
      final id = operation.id;
      if (cutIds.exists(id) || operation.accessVia != null
        || (operation.kind != materia.tooling.panel.PanelPlan.PanelOperationKind.Drill && operation.kind
        != materia.tooling.panel.PanelPlan.PanelOperationKind.Pocket)) {
        throw "Invalid/duplicate mold cut";
      }
      cutIds.set(id, true);
      cuts.push({operation: operation, pose: frame(rawPose ?? std.json.JsonValue.Null)});
    }
    cuts.sort((a, b) -> std.Comparison.compare(a.operation.id, b.operation.id));

    for (rawProfile in array(r, "profiles", 32)) {
      final p = materia.casting.CastingRecordCodec.requireObject(rawProfile, "mold volume");
      object(p, ["panelId", "operationId", "contour", "pose", "depth", "subtract"]);
      final rawPose = materia.casting.CastingRecordCodec.jsonField(p, "pose");
      final rawContour = materia.casting.CastingRecordCodec.jsonField(p, "contour");
      final pose = frame(rawPose ?? std.json.JsonValue.Null);
      final depth = number(p, "depth");
      if (depth <= 0) throw "Invalid mold profile depth";
      final subtract = [for (region in array(p,
        "subtract", 128)) CastingRegionCodec.snapshot(region)];
      subtract.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
      profiles.push({
        panelId: text(p, "panelId"),
        operationId: text(p, "operationId"),
        contour: PanelCodec.contourSnapshot(rawContour ?? std.json.JsonValue.Null),
        pose: pose,
        depth: depth,
        subtract: subtract
      });
    }
    final regions = [for (region in array(r,
      "regions", 128)) CastingRegionCodec.snapshot(region)];
    regions.sort((a, b) -> std.Comparison.compare(ToolingCodec.canonical(a), ToolingCodec.canonical(b)));
    if (pieces.length == 0 && profiles.length == 0 && regions.length == 0) throw "Invalid mold volume pieces";
    return {id: text(r, "id"), material: material, pieces: pieces, regions: regions, profiles: profiles, cuts: cuts};
  }
}
