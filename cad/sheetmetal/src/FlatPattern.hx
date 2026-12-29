package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendSeam.SeamInterval;
import materia.cad.sheetmetal.FlatDomain.FlatOwner;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/** A fresh exact developed blank. Its X axis follows material grain when grain is authored. */
class FlatPattern {
  final domainData:Array<FlatDomain>;
  final regionData:Array<WallOutline>;
  final bendData:Array<FlatBend>;
  function new(public final material:SheetMaterial,
      public final plane:Plane,
      domains:Array<FlatDomain>,
      regions:Array<WallOutline>,
      bends:Array<FlatBend>) {
    domainData = domains.copy();
    regionData = regions.copy();
    bendData = bends.copy();
  }
  public function domains():ReadonlyArray<FlatDomain> {
    return domainData;
  }
  public function regions():ReadonlyArray<WallOutline> {
    return regionData;
  }
  public function bends():ReadonlyArray<FlatBend> {
    return bendData;
  }
  public function area():Float {
    var result = 0.0;
    for (region in regionData) result += region.area();
    return result;
  }
  public function bounds():SheetBounds {
    final result = SheetBounds();
    for (region in regionData) {
      for (segment in region.loops()[0]) {
        for (point in segment.extrema()) {
          result.include(Vector(point.x,
            point.y));
        }
      }
    }
    return result;
  }
  static function identified(outline:WallOutline, owner:String):WallOutline {
    final identities = outline.identities();
    for (i in 0...identities.length) {
      for (j in 0...identities[i].length) {
        identities[i][j] = owner
          + ":edge:" + identities[i][j];
      }
    }
    final loops = outline.loops();
    return WallOutline(loops[0], loops.slice(1), identities, outline.origins());
  }
  public static function of(sheet:Sheet):FlatPattern {
    final evaluated = sheet.evaluate(sheet.flat());
    var plane = sheet.placement.plane;
    final grain = sheet.material.grainAngle;
    if (grain != null) {
      plane = Plane(plane.origin,
        plane.xDirection.scale(Math.cos(grain)).add(plane.yDirection.scale(Math.sin(grain))),
        plane.normal);
    }
    final domains:Array<FlatDomain> = [];
    final bends:Array<FlatBend> = [];
    for (wall in sheet.walls()) {
      domains.push(FlatDomain(FlatOwner.Wall(wall.id),
        identified(SheetProfile.transform(wall.outline, evaluated.wall(wall.id).plane, plane), "wall:" + wall.id)));
    }
    for (bend in sheet.bends()) {
      final zone = evaluated.bend(bend.id);
      final material = bend.materialRegions(zone.allowance);
      for (region in material) {
        domains.push(FlatDomain(FlatOwner.Bend(bend.id),
          identified(SheetProfile.transform(region, zone.frame.plane, plane), "bend:" + bend.id)));
      }
      final guide = Segment.line(Vec2(zone.allowance / 2, 0), Vec2(zone.allowance / 2, zone.width));
      final intervals:Array<SeamInterval> = [];
      for (region in material) {
        for (interval in BendSeam.materialIntervals(region, guide)) intervals.push(interval);
      }
      final lines:Array<Segment> = [];
      for (interval in BendSeam.union(intervals)) {
        final a = guide.point(interval.first);
        final b = guide.point(interval.last);
        final start = plane.toLocal(zone.frame.plane.toWorld(Vector(a.x, a.y)));
        final end = plane.toLocal(zone.frame.plane.toWorld(Vector(b.x, b.y)));
        lines.push(Segment.line(Vec2(start.x, start.y), Vec2(end.x, end.y)));
      }
      final start = plane.toLocal(zone.frame.plane.toWorld(Vector(guide.start.x, guide.start.y)));
      final end = plane.toLocal(zone.frame.plane.toWorld(Vector(guide.end.x, guide.end.y)));
      final foldGuide = Segment.line(Vec2(start.x, start.y), Vec2(end.x, end.y));
      bends.push(FlatBend({
        id: bend.id,
        angle: bend.angle,
        innerRadius: bend.radius,
        allowance: zone.allowance,
        nominalWidth: zone.width,
        ripped: sheet.isRipped(bend.id),
        guide: foldGuide,
        segments: lines
      }));
    }
    bends.sort(function(a:FlatBend, b:FlatBend):Int {
      return if (a.id < b.id) -1 else if (a.id > b.id) 1 else 0;
    });
    final regions = OutlineBoolean.unionMany([for (domain in domains) domain.outline]);
    return FlatPattern(sheet.material, plane, domains, regions, bends);
  }
}
