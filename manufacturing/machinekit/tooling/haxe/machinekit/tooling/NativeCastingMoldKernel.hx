package machinekit.tooling;

import cadkit.modeling.Part;
import cadkit.modeling.Scope;
import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingRegion;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDocument;
import materia.tooling.casting.CastingMoldKernel;
import materia.tooling.casting.CastingMoldKernel.CastingMassProperties;
import materia.tooling.casting.CastingMoldKernel.CastingRegionMoments;

/** Exact CAD queries used by non-box planning. Caches retain numbers only;
 * every native resource closes before a query returns, including throw paths.
 */
class NativeCastingMoldKernel implements CastingMoldKernel {
  final regionCache:Map<String, CastingRegionMoments> = [];
  final regionKeys:Array<String> = [];
  final massCache:Map<String, CastingMassProperties> = [];
  final massKeys:Array<String> = [];
  static inline final CACHE_LIMIT = 4096;

  public function new() {}

  public function bounds(region:CastingRegion, affectedId:String):materia.casting.Box3 {
    var scope = new Scope();
    defer scope.close();
    var source = scope.own(machinekit.structural.CastingRegionCad.part(region));
    var intervals:Array<Array<Float>> = [];
    for (axis in 0...3) {
      var frame = CastingSectionContours.normalFrame({
        x: axis == 0 ? 1 : 0,
        y: axis == 1 ? 1 : 0,
        z: axis == 2 ? 1 : 0
      },
        affectedId);
      var local = scope.own(machinekit.assembly.PosedParts.moved(source, F.inverse(frame)));
      var geometry = new CastingFillGeometry(affectedId, local);
      defer geometry.close();
      intervals.push(geometry.heightInterval());
    }
    var result = {
      x: intervals[0][0],
      y: intervals[1][0],
      z: intervals[2][0],
      width: intervals[0][1] - intervals[0][0],
      depth: intervals[1][1] - intervals[1][0],
      height: intervals[2][1] - intervals[2][0]
    };
    return result;
  }

  public function moments(region:CastingRegion):CastingRegionMoments {
    var key = ToolingCodec.digest(region);
    var cached = regionCache.get(key);
    if (cached != null) return copy(cached);
    var result:CastingRegionMoments;
    switch region {
      case Intersection(children) if (children.length == 2):
        var a = machinekit.structural.CastingRegionCad.part(children[0]);
        defer a.close();
        var b = machinekit.structural.CastingRegionCad.part(children[1]);
        defer b.close();
        if (a.isEmpty() || b.isEmpty() || a.intersectionVolume(b) <= 0.0) {
          result = {volumeMm3: 0, firstMomentMm4: {x: 0, y: 0, z: 0}};
        } else {
          var part = machinekit.structural.CastingRegionCad.part(region);
          defer part.close();
          result = measure(part);
        }
      case _:
        var part = machinekit.structural.CastingRegionCad.part(region);
        defer part.close();
        result = measure(part);
    }
    if (regionKeys.length >= CACHE_LIMIT) {
      var oldest = regionKeys.shift();
      if (oldest != null) regionCache.remove(oldest);
    }
    regionKeys.push(key);
    regionCache.set(key, copy(result));
    return result;
  }

  public function section(region:CastingRegion, plane:materia.assembly.AssemblyRecord.AssemblyFrame,
      affectedId:String):Array<materia.casting.CastingSection.CastingSectionContour> {
    var source = machinekit.structural.CastingRegionCad.part(region);
    defer source.close();
    var result = CastingSectionContours.section(source, plane, affectedId);
    return result;
  }

  public function prismaticSection(region:CastingRegion,
      direction:{x:Float, y:Float, z:Float},
      toleranceMm3:Float,
      affectedId:String):Null<materia.casting.CastingSection.CastingPrismSection> {
    if (!Math.isFinite(toleranceMm3) || toleranceMm3 < 0) throw "Invalid prism tolerance: " + affectedId;
    var frame = CastingSectionContours.normalFrame(direction, affectedId), scope = new Scope();
    try {
      var source = scope.own(machinekit.structural.CastingRegionCad.part(region));
      if (source.isEmpty()) {
        scope.close();
        return null;
      }
      var local = scope.own(machinekit.assembly.PosedParts.moved(source, F.inverse(frame)));
      var geometry = new CastingFillGeometry(affectedId, local), interval:Array<Float>;
      {
        defer geometry.close();
        interval = geometry.heightInterval();
      }
      var depth = interval[1] - interval[0];
      if (depth <= 0) {
        scope.close();
        return null;
      }
      var contours:Array<materia.casting.CastingSection.CastingSectionContour>;
      try contours = CastingSectionContours.section(local,
        F.translation(0, 0, (interval[0] + interval[1]) / 2),
        affectedId) catch (error:Exception) {
          var message = '$error';
          if (!message.contains("Unsupported section curve")
            && !message.contains("Ambiguous section junction")) {
            throw error;
          }
          scope.close();
          return null;
        }
      if (contours.length == 0) {
        scope.close();
        return null;
      }
      var pose = F.compose(frame, F.translation(0, 0, interval[0]));
      var candidate =
        scope.own(machinekit.structural.CastingRegionCad.part(materia.tooling.casting.MoldRegions.section(contours,
        pose,
        depth)));
      var missing = scope.own(source.subtractAll([candidate])), excess = scope.own(candidate.subtractAll([source]));
      var difference = missing.volume() + excess.volume();
      if (!Math.isFinite(difference)) throw "Nonfinite prism difference: " + affectedId;
      var result:materia.casting.CastingSection.CastingPrismSection = {pose: pose, depth: depth, contours: contours};
      scope.close();
      return difference <= toleranceMm3 ? result : null;
    } catch (error:Exception) {
      scope.close();
      throw error;
    }
  }

  public function prismaticBands(region:CastingRegion,
      width:Float, depth:Float, height:Float, id:String):Array<materia.casting.CastingSection.CastingSectionBand> {
    var source = machinekit.structural.CastingRegionCad.part(region);
    var levels:Array<Float> = [];
    {
      defer source.close();
      for (index in 0...source.shape.subshapeCount(CadKit.ShapeKind.Vertex)) {
        var vertex = source.shape.subshape(CadKit.ShapeKind.Vertex, index);
        defer vertex.close();
        levels.push(vertex.position().get_z());
      }
    }
    std.Comparison.sort(levels);
    var unique:Array<Float> = [];
    for (level in levels) {
      if (unique.length == 0 || level - unique[unique.length - 1] > 1e-7) unique.push(level);
    }
    levels = unique;
    if (levels.length < 2) throw "Solid has no positive prismatic depth: " + id;
    levels[0] = 0;
    levels[levels.length - 1] = height;
    var bands:Array<materia.casting.CastingSection.CastingSectionBand> = [];
    var index = levels.length - 1;
    while (index > 0) {
      var top = levels[index], bottom = levels[index - 1];
      index--;
      if (top - bottom < 1e-7) continue;
      var slice:CastingRegion = Intersection([
        region,
        materia.tooling.casting.MoldRegions.box({
          x: 0,
          y: 0,
          z: bottom,
          width: width,
          depth: depth,
          height: top - bottom
        })
      ]);
      var prism = prismaticSection(slice, {x: 0, y: 0, z: 1}, 1e-6, id);
      if (prism == null) throw "Non-prismatic machining band " + bottom + ".." + top + " mm";
      bands.push({topMm: top, bottomMm: bottom, contours: prism.contours});
    }
    return bands;
  }

  static function copy(value:CastingRegionMoments):CastingRegionMoments return {
    volumeMm3: value.volumeMm3,
    firstMomentMm4: {x: value.firstMomentMm4.x, y: value.firstMomentMm4.y, z: value.firstMomentMm4.z}
  };

  static function measure(part:Part):CastingRegionMoments {
    if (part.isEmpty()) return {volumeMm3: 0, firstMomentMm4: {x: 0, y: 0, z: 0}};
    var properties = part.massProperties(), volume = properties.volume, center = properties.centerOfMass;
    var result = {volumeMm3: volume,
      firstMomentMm4: {x: volume * center.x, y: volume * center.y, z: volume * center.z}};
    for (value in [volume, result.firstMomentMm4.x, result.firstMomentMm4.y,
      result.firstMomentMm4.z]) {
      if (!Math.isFinite(value)) throw "Nonfinite native casting moments";
    }
    if (volume < 0) throw "Negative native casting volume";
    return result;
  }

  public function castingMass(document:ToolingDocument):CastingMassProperties {
    var d = ToolingCodec.copy(document), key = ToolingCodec.documentFingerprint(d);
    var cached = massCache.get(key);
    if (cached != null) return copyMass(cached);
    var scope = new Scope();
    var total = {mass: 0.0, x: 0.0, y: 0.0, z: 0.0};
    {
      defer scope.close();
      var resin = scope.own(ToolingSourceCasting.fromInput(d.input).geometry());
      total = contribution(total, measure(resin), d.setup.sourceToMold, d.recipe.mixDensityKgM3);
      for (insert in d.input.inserts) {
        var local = scope.own(ToolingInsertCad.component(insert).geometry());
        local.shape.setThreadedFaces([]);
        var parts = [local];
        var spec:materia.casting.InsertSpec = {
          body: insert.body,
          holes: insert.holes,
          origin: insert.origin,
          interfaces: insert.interfaces,
          anchorage: insert.anchorage
        };
        var hardwareCache = new machinekit.assembly.PosedParts();
        defer hardwareCache.close();
        for (hardware in machinekit.structural.InsertAnchorGeometry.components(spec)) {
          var placed = scope.own(hardwareCache.posed(hardware.part, hardware.pose));
          placed.shape.setThreadedFaces([]);
          parts.push(placed);
        }
        var steel = scope.own(Part.fuseAll(parts));
        total = contribution(total, measure(steel), F.compose(d.setup.sourceToMold, insert.pose),
          d.recipe.steelDensityKgM3);
      }
    }
    if (!Math.isFinite(total.mass + total.x + total.y + total.z)
      || total.mass <= 0) {
      throw "Invalid native casting mass: " + d.input.id;
    }
    var result = {
      massKg: total.mass,
      centerOfMassMoldMm: {x: total.x / total.mass, y: total.y / total.mass, z: total.z / total.mass}
    };
    if (massKeys.length >= CACHE_LIMIT) {
      var oldest = massKeys.shift();
      if (oldest != null) massCache.remove(oldest);
    }
    massKeys.push(key);
    massCache.set(key, copyMass(result));
    return result;
  }

  public function resinIntersections(document:ToolingDocument, regions:Array<CastingRegion>):Array<Float> {
    if (regions.length == 0) return [];
    var d = ToolingCodec.copy(document), scope = new Scope();
    defer scope.close();
    var posed = new machinekit.assembly.PosedParts();
    defer posed.close();
    var resin = scope.own(posed.posed(ToolingSourceCasting.fromInput(d.input), d.setup.sourceToMold));
    var bounds = resin.shape.bounds();
    var low = cadkit.modeling.Vector.fromNative(bounds.get_min()),
      high = cadkit.modeling.Vector.fromNative(bounds.get_max());
    var height = Math.min(high.z, d.setup.fillHeightMm) - low.z;
    var volumes:Array<Float> = [];
    if (height > 0) {
      var filled:Part;
      if (high.z <= d.setup.fillHeightMm + 1e-7) {
        filled = resin;
      } else {
        var clip = scope.own(machinekit.component.PartRecordings.evaluate(b -> b.boxBetween(low.x, high.x, low.y,
          high.y, low.z, low.z + height)));
        filled = scope.own(resin.intersect(clip));
      }
      for (region in regions) {
        var query = new Scope();
        defer query.close();
        var candidate = query.own(machinekit.structural.CastingRegionCad.part(region));
        volumes.push(filled.intersectionVolume(candidate));
      }
    } else {
      for (_ in regions) volumes.push(0);
    }
    return volumes;
  }

  static function copyMass(value:CastingMassProperties):CastingMassProperties return {
    massKg: value.massKg,
    centerOfMassMoldMm: {x: value.centerOfMassMoldMm.x, y: value.centerOfMassMoldMm.y, z: value.centerOfMassMoldMm.z}
  };

  static function contribution(total:{mass:Float, x:Float, y:Float, z:Float},
      moments:CastingRegionMoments,
      pose:materia.assembly.AssemblyRecord.AssemblyFrame,
      densityKgM3:Float):{
        mass:Float,
        x:Float,
        y:Float,
        z:Float
      } {
    if (moments.volumeMm3 == 0) return total;
    var factor = densityKgM3 * 1e-9, first = moments.firstMomentMm4;
    var center = F.transformPoint(pose,
      first.x / moments.volumeMm3,
      first.y / moments.volumeMm3,
      first.z / moments.volumeMm3);
    var mass = moments.volumeMm3 * factor;
    return {
      mass: total.mass + mass,
      x: total.x + mass * center.x,
      y: total.y + mass * center.y,
      z: total.z + mass * center.z
    };
  }
}
