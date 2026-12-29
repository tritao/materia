import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.ManufacturedSheetMotion;
import materia.machine.pressbrake.planning.PressSheetPose;
import materia.machine.pressbrake.planning.PressStationGeometry;
import materia.material.sheetmetal.SheetDiagnosis;

/** Press placement checks use physical contact construction and independent symmetry assertions. */
class BendSetupChecks {
  public static function main():Void run();

  static function near(actual:Float, expected:Float, label:String):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > 1e-8) throw label + ": " + actual + " != " + expected;
  }

  public static function run():Void {
    final tooling = ProcessTooling("acute", "v12", 0.5, Math.PI / 6, 12, Math.PI / 6, 0.5);
    final rule = ProcessBendRule(tooling);
    final stock = SheetMaterial("placement-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: rule,
      mechanical: {
        uts: 400,
        yield: 250,
        youngs: 205000
      }
    });
    final sheet = SheetDemoParts.p3(stock);
    final station = PressStationGeometry("v12", 800, 7, 880);
    for (bend in sheet.bends()) {
      for (reverse in [false, true]) {
        final process = rule.predict(stock, bend.angle, bend.edgeA.span.length());
        final orientation = BendOrientation(bend.angle > 0, reverse, -10);
        final initial = sheet.flat();
        final motion = ManufacturedSheetMotion(sheet, initial, bend.id, tooling, station, orientation);
        // The physical driver owns a snapshot; edits to the caller's state cannot move it.
        for (other in sheet.bends()) initial.set(other.id, other.angle);
        for (fraction in [0.0, 1e-8, 0.25, 0.5, 0.75, 1.0]) {
          final state = sheet.flat().set(bend.id, process.loadedAngle * fraction);
          final pose = PressSheetPose.at(sheet, state, bend.id, process, tooling, station, orientation);
          final zone = pose.evaluation.bend(bend.id);
          final mid = pose.placement.plane.toWorld(zone.point(0.5, zone.width / 2,
            orientation.faceAUp ? 0 : stock.thickness));
          near(mid.x, orientation.bedCenter, "Bend centre follows authored lateral placement");
          near(mid.y, station.punchLineY, "Bend midpoint stays below punch line");
          near(mid.z, station.dieTopHeight - pose.depth, "Concave midpoint follows ram contact depth");
          final before = pose.placement.direction(zone.frame.plane.xDirection.scale(-1));
          final after = pose.placement.direction(zone.endFrame().plane.xDirection);
          near(before.z, after.z, "Both flanges rise symmetrically");
          if (before.z < -1e-8) throw "Press placement bends down toward the die";
          if (fraction == 0) near(pose.depth, -stock.thickness, "Flat contact lies one thickness above die");
          if (fraction == 1) near(pose.depth, process.depth, "Loaded placement reaches predicted depth");
          final measured = motion.atDepth(pose.depth);
          near(measured.evaluation.bend(bend.id).angle, zone.angle, "Measured depth recovers the signed loaded angle");
          for (wall in sheet.walls()) {
            final actual = measured.wall(wall.id);
            final expected = pose.wall(wall.id);
            near(actual.plane.origin.subtract(expected.plane.origin).length(), 0,
              "Measured depth recovers the wall position");
            near(actual.plane.normal.subtract(expected.plane.normal).length(), 0,
              "Measured depth recovers the wall normal");
          }
        }
        for (invalidDepth in [Math.NaN, motion.contactDepth - 0.01, motion.limitDepth + 0.01]) {
          var refused = false;
          try {
            motion.atDepth(invalidDepth);
          } catch (failure:SheetDiagnosis) {
            refused = failure.code == "press.measured-depth";
          }
          if (!refused) throw "Invalid measured contact depth was accepted";
        }
        var rejected = false;
        try {
          PressSheetPose.at(sheet, sheet.flat(), bend.id, process, tooling, station,
            BendOrientation(!orientation.faceAUp, reverse, -10));
        } catch (failure:SheetDiagnosis) {
          rejected = failure.code == "press.bend-face";
        }
        if (!rejected) throw "Wrong face was accepted for upward bending";
      }
    }
    trace("Press bend placement checks passed");
  }
}
