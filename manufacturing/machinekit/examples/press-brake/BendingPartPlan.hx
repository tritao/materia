import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.process.AirBending;
import cadkit.sheetmetal.process.ProcessBendRule;
import machinekit.fluid.CylinderPhaseSpeeds;
import machinekit.pressbrake.DieProfile;
import machinekit.pressbrake.ToolLayout;
import machinekit.pressbrake.ToolRow;
import machinekit.pressbrake.ToolSegment;
import machinekit.pressbrake.ToolStation;
import machinekit.pressbrake.ToolingCatalogue;
import machinekit.pressbrake.planning.BendSearchResult;
import machinekit.pressbrake.planning.BendSequencer;
import machinekit.pressbrake.planning.BendTimeModel;
import machinekit.pressbrake.planning.BendTransitionCheck;
import machinekit.pressbrake.planning.CoalPrismQuery;
import machinekit.pressbrake.planning.GeometricGripCheck;
import machinekit.pressbrake.planning.GripperBox;
import machinekit.pressbrake.planning.PressGeometry;

/** The reference stock and compatible press used together by the cell reach study. */
class BendingPartPlan {
  public final press:PressBrake;
  public final sheet:Sheet;
  public final part:Int;

  public function new(part:Int, ?phases:CylinderPhaseSpeeds, installedTooling:Bool = true,
      formedDieHeight:Float = 100) {
    if (part < 1 || part > 4) throw "Bending cell reach supports reference parts P1 through P4";
    this.part = part;
    if (part == 1) press = new PressBrake(true, null, phases, 30, installedTooling);
    else {
      var punch = ToolingCatalogue.gooseneck();
      var punches = new ToolRow([new ToolSegment(Punch(punch), 100), new ToolSegment(Punch(punch), 50)], [0]);
      // Assumed taller block keeps the complete service hardware above the bed for
      // the Z/hat stock faces. Its section and process still come from the V12 groove.
      var referenceDie = ToolingCatalogue.raisedV12();
      var die = new DieProfile('cell-v12-raised-$formedDieHeight-88-r1', referenceDie.groove, referenceDie.width,
        formedDieHeight);
      var dies = new ToolRow([new ToolSegment(SingleV(die), 200)], []);
      press = new PressBrake(true, new ToolLayout(1600, [new ToolStation("gooseneck-V12", punches, dies, 700)]), phases,
        30, installedTooling, 25);
    }
    var tooling = press.toolLayout.stations()[0].processTooling();
    var reference = SheetDemoParts.materialA();
    // The reference stock keeps its K table; the installed tooling supplies its air-bend radii.
    var stock = reference.withProcess(new ProcessBendRule(tooling));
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
    var geometry = PressGeometry.of(press), query = new CoalPrismQuery();
    var grip = new GeometricGripCheck(geometry,
      new GripperBox(BendingVacuumTool.PITCH_X + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.PITCH_Y + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.BAR_HEIGHT + BendingVacuumTool.CUP_HEIGHT + BendingVacuumTool.SUPPORT_THICKNESS),
      query);
    var timing = new BendTimeModel(press.phaseSpeeds, 1, 3, 1, 4, 2, 200, 100, 0.3);
    var checker = factory == null ? new BendingToolGripCheck(geometry, grip) : factory.create(geometry, grip);
    var planner = new BendSequencer(geometry, new AirBending(), timing, checker, query, transition);
    var candidates = grip.candidates(sheet, [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]);
    return planner.plan(sheet, candidates, 20, null, 100000, maxSetups, initialFaceAUp);
  }
}
