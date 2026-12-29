import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendZone;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.drawing.dxf.Segment;
import materia.machine.pressbrake.planning.BendPrismProfile;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.ConvexPrism;
import materia.material.sheetmetal.KFactorTable;
import materia.spatial.Vec2;

/** Bend pieces follow exact FK datums and preserve developed holes through bounded curved mapping. */
class BendPrismChecks {
  static var checks:Int = 0;
  public static function main():Void run();
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function sheet(angle:Float, radius:Float):Sheet {
    final stock = SheetMaterial("bend-collision-steel",
      1.5,
      {
        kFactors: KFactorTable([0], [0.5]),
        mechanical: {uts: 400, yield: 250, youngs: 205000}
      });
    final part = SheetBuilder(stock);
    final result = part.sheet;
    final root = part.wall(WallOutline.rectangle(50, 100));
    part.flange(root, 1, 40, angle, radius);
    return result;
  }
  static function volume(profile:BendPrismProfile):Float {
    var result = 0.0;
    for (piece in profile.pieces()) {
      final vertices = piece.vertices();
      final count = (vertices.length / 2).toInt();
      var area = Vector();
      for (i in 0...count) {
        area = area.add(vertices[i].subtract(vertices[0]).cross(vertices[(i
          + 1) % count].subtract(vertices[0])));
      }
      result += Math.abs(area.dot(piece.extrusion)) / 2;
    }
    return result;
  }
  static function probe(point:Vector):ConvexPrism {
    final x = point.x;
    final y = point.y;
    final z = point.z;
    return ConvexPrism("probe",
      [
        Vector(x - 0.01, y - 0.01, z - 0.01),
        Vector(x + 0.01, y - 0.01, z - 0.01),
        Vector(x + 0.01, y + 0.01, z - 0.01),
        Vector(x - 0.01, y + 0.01, z - 0.01)
      ],
      Vector(0, 0, 0.02));
  }
  static function overlaps(profile:BendPrismProfile, point:Vector):Bool {
    final query = CoalPrismQuery();
    final target = probe(point);
    for (piece in profile.pieces()) {
      if (query.overlap(piece, target)) return true;
    }
    return false;
  }
  static function uncut(profile:BendPrismProfile, zone:BendZone):Void {
    check(profile.error <= 0.01 + 1e-10, "Bend curvature error stays within its requested bound");
    var expected = zone.allowance * zone.thickness * zone.width;
    if (zone.angle != 0) {
      final delta = Math.abs(zone.angle) / profile.pieces().length;
      expected *= Math.sin(delta) / delta;
    }
    check(Math.abs(volume(profile) - expected) < 1e-5, "Independent polygonal annular-sector volume");
    check(overlaps(profile, zone.point(0.3, 50, zone.thickness / 2)), "Material probe follows the bend FK");
  }
  public static function run():Void {
    checks = 0;
    for (sign in [1.0, -1.0]) {
      final graph = sheet(sign * Math.PI / 2, 2);
      final bend = graph.bends()[0];
      for (fraction in [0.0, 1e-8, 0.4, 1.0]) {
        final zone = graph.evaluate(graph.flat().set(bend.id, bend.angle * fraction)).bend(bend.id);
        uncut(BendPrismProfile.of(bend, zone), zone);
      }
      final tooling = ProcessTooling("acute", "v12", 0.5, Math.PI / 6, 12, Math.PI / 6, 0.5);
      final prediction = AirBending().predict(graph.material, tooling, bend.angle, 100);
      final loadedBend = graph.updateBend(bend.id, bend.angle, prediction.innerRadius);
      graph.checkStroke(bend.id, prediction);
      final loadedZone = graph.evaluate(graph.flat().set(bend.id, prediction.loadedAngle)).bend(bend.id);
      uncut(BendPrismProfile.of(loadedBend, loadedZone), loadedZone);
      final allowance = graph.bendAllowance(loadedBend);
      final hole = WallOutline.polygon([
        Vec2(allowance * 0.4, 40),
        Vec2(allowance * 0.6, 40),
        Vec2(allowance * 0.6, 60),
        Vec2(allowance * 0.4, 60)
      ]);
      final cutBend = graph.cutBend(bend.id, hole, "collision-hole");
      for (fraction in [0.0, 0.4, 1.0]) {
        final zone = graph.evaluate(graph.flat().set(bend.id, bend.angle * fraction)).bend(bend.id);
        final profile = BendPrismProfile.of(cutBend, zone);
        check(profile.error <= 0.01 + 1e-8, "Cut mapping error includes curvature and varying thickness normal");
        check(!overlaps(profile, zone.point(0.5, 50, zone.thickness / 2)), "Developed hole stays empty after folding");
        check(overlaps(profile, zone.point(0.2, 50, zone.thickness / 2)), "Uncut bend material remains present");
      }
      final hem = sheet(sign * Math.PI, 0);
      final hemBend = hem.bends()[0];
      final hemZone = hem.evaluate(hem.folded()).bend(hemBend.id);
      uncut(BendPrismProfile.of(hemBend, hemZone), hemZone);
      final hemAllowance = hem.bendAllowance(hemBend);
      final cutHem = hem.cutBend(hemBend.id,
        WallOutline.polygon([
          Vec2(hemAllowance * 0.4, 40),
          Vec2(hemAllowance * 0.6, 40),
          Vec2(hemAllowance * 0.6, 60),
          Vec2(hemAllowance * 0.4, 60)
        ]),
        "hem-collision-hole");
      final cutHemProfile = BendPrismProfile.of(cutHem, hemZone);
      check(cutHemProfile.error <= 0.01 + 1e-8, "Zero-radius hem cut mapping stays bounded");
      check(!overlaps(cutHemProfile, hemZone.point(0.5, 50, hemZone.thickness / 2)), "Cut hem hole remains empty");
      check(overlaps(cutHemProfile, hemZone.point(0.2, 50, hemZone.thickness / 2)), "Cut hem material remains present");
      final rounded = sheet(sign * Math.PI / 2, 2);
      final roundedBend = rounded.bends()[0];
      final roundedAllowance = rounded.bendAllowance(roundedBend);
      final roundedCut = rounded.cutBend(roundedBend.id,
        WallOutline([Segment.arc(Vec2(roundedAllowance / 2, 50), roundedAllowance / 10, 0, 2 * Math.PI)]),
        "round-collision-hole");
      final roundedZone = rounded.evaluate(rounded.folded()).bend(roundedBend.id);
      final roundedProfile = BendPrismProfile.of(roundedCut, roundedZone);
      check(roundedProfile.error <= 0.01 + 1e-8, "Circular cut includes developed and mapped error");
      check(!overlaps(roundedProfile, roundedZone.point(0.5, 50, roundedZone.thickness / 2)),
        "Circular developed cut stays empty");
      check(overlaps(roundedProfile, roundedZone.point(0.2, 50, roundedZone.thickness / 2)),
        "Material beside circular cut remains present");
    }
    trace("Bend prism checks passed (" + checks + " assertions)");
  }
}
