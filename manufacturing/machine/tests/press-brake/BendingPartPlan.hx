import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.machine.fluid.CylinderPhaseSpeeds;
import materia.machine.pressbrake.DieProfile;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.BendSearchResult;
import materia.machine.pressbrake.planning.BendSequencer;
import materia.machine.pressbrake.planning.BendTimeModel;
import materia.machine.pressbrake.planning.BendTransitionCheck;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripperBox;
import materia.machine.pressbrake.planning.PressGeometry;

/** The reference stock and compatible press used together by the cell reach study. */
class BendingPartPlan {
  public final press:PressBrake;
  public final sheet:Sheet;

  public function new(public final part:Int, ?phases:CylinderPhaseSpeeds, installedTooling:Bool = true,
      formedDieHeight:Float = 100) {
    if (part < 1 || part > 4) throw "Bending cell reach supports reference parts P1 through P4";
    if (part == 1) {
      press = PressBrake(true, null, phases, 30, installedTooling);
    }
    else {
      final punch = ToolingCatalogue.gooseneck();
      final punches = ToolRow([ToolSegment(Punch(punch), 100), ToolSegment(Punch(punch), 50)], [0]);
      // Assumed taller block keeps the complete service hardware above the bed for
      // the Z/hat stock faces. Its section and process still come from the V12 groove.
      final referenceDie = ToolingCatalogue.raisedV12();
      final die = DieProfile('cell-v12-raised-$formedDieHeight-88-r1', referenceDie.groove, referenceDie.width,
        formedDieHeight);
      final dies = ToolRow([ToolSegment(SingleV(die), 200)], []);
      press = PressBrake(true, ToolLayout(1600, [ToolStation("gooseneck-V12", punches, dies, 700)]), phases,
        30, installedTooling, 25);
    }
    final tooling = press.toolLayout.stations()[0].processTooling();
    final reference = SheetDemoParts.materialA();
    // The reference stock keeps its K table; the installed tooling supplies its air-bend radii.
    final stock = reference.withProcess(ProcessBendRule(tooling));
    sheet = switch part {
      case 1: SheetDemoParts.p1(stock);
      case 2: SheetDemoParts.p2(stock);
      case 3: SheetDemoParts.p3(stock);
      case _: SheetDemoParts.p4(stock);
    };
  }

  /** Derive a program with the current cell placement participating in grip choice. */
  public function plan(?factory:BendingGripCheckFactory, maxSetups:Int = 100000, initialFaceAUp:Bool = true,
      ?transition:BendTransitionCheck):BendSearchResult {
    final geometry = PressGeometry.of(press);
    final query = CoalPrismQuery();
    final grip = GeometricGripCheck(geometry,
      GripperBox(BendingVacuumTool.PITCH_X + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.PITCH_Y + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.BAR_HEIGHT + BendingVacuumTool.CUP_HEIGHT + BendingVacuumTool.SUPPORT_THICKNESS),
      query);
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
    final checker = factory?.create(geometry, grip) ?? BendingToolGripCheck(geometry, grip);
    final planner = BendSequencer(geometry, AirBending(), timing, checker, query, transition);
    final candidates = grip.candidates(sheet, [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]);
    return planner.plan(sheet, candidates, 20, null, 100000, maxSetups, initialFaceAUp);
  }
}
