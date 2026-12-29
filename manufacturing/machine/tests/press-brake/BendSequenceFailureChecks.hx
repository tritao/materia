import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.BendSequencer;
import materia.machine.pressbrake.planning.BendTimeModel;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripperBox;
import materia.machine.pressbrake.planning.PressGeometry;

/** A narrow channel must name the physical punch interference after exhausting both orders. */
class BendSequenceFailureChecks {
  public static function main():Void run();
  public static function run():Void {
    final station = ToolStation("straight-raised-V12",
      ToolRow([
        ToolSegment(Punch(ToolingCatalogue.straight()), 100),
        ToolSegment(Punch(ToolingCatalogue.straight()), 50)
      ],
      [0]),
      ToolRow([ToolSegment(SingleV(ToolingCatalogue.raisedV12()), 200)], []),
      700);
    final press = PressBrake(true, ToolLayout(1600, [station]), null, 30);
    final stock = SheetMaterial("sequence-steel",
      1.5,
      {
        kFactors: SheetDemoParts.kFactorsA(),
        process: ProcessBendRule(station.processTooling()),
        mechanical: {uts: 400, yield: 250, youngs: 205000}
      });
    final part = SheetBuilder(stock);
    final sheet = part.sheet;
    final root = part.wall(WallOutline.rectangle(15, 120));
    final radius = stock.defaultRadius(Math.PI / 2);
    part.flange(root, 1, 40, Math.PI / 2, radius);
    part.flange(root, 3, 40, Math.PI / 2, radius);
    final geometry = PressGeometry.of(press);
    final prisms = CoalPrismQuery();
    final grips = GeometricGripCheck(geometry, GripperBox(10, 10, 15), prisms);
    final timing = BendTimeModel(press.phaseSpeeds, {
      handlingSec: 1,
      flipSec: 3,
      turnSec: 1,
      regripSec: 4,
      stationSec: 2,
      transferSpeed: 200,
      gaugeSpeed: 100,
      dwellSec: 0.3
    });
    final search = BendSequencer(geometry, AirBending(), timing, grips, prisms);
    switch search.plan(sheet, grips.candidates(sheet), 20) {
      case NoSequence(failures):
        var firstOrder = false;
        var secondOrder = false;
        for (failure in failures) {
          trace(failure.completed().join(",") + ": " + failure.diagnosis.toString());
          final completed = failure.completed();
          if (completed.length == 1 && failure.diagnosis.code
            == "press.collision") {
            for (element in failure.diagnosis.elements) {
              if (element.startsWith("punch:")) {
                if (completed[0] == 1) firstOrder = true;
                if (completed[0] == 2) secondOrder = true;
              }
            }
          }
        }
        if (!firstOrder
          || !secondOrder) {
          throw "Exhausted channel search must retain the proved punch collision in both orders";
        }
      case Planned(_):
        throw "Narrow channel must refuse every order that hits the straight punch";
      case SearchLimit(_, reason):
        throw "Collision refusal must exhaust the domain: " + reason.toString();
    }
    trace("Bend sequence collision refusal passed");
  }
}
