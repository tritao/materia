import materia.machine.robotics.CobotClass;
import materia.project.SceneArtifact;
import materia.spatial.Vec2;
import std.bytes.Bytes;

/** Reference cell missions use checked mounted-tool reach and preserve the same physical stock through every bend. */
class BendingCellPreview {
  public static function preview():Bytes return build(1);
  public static function clampRegrip():Bytes return build(1, true);
  public static function p2():Bytes return build(2);
  public static function p3():Bytes return build(3);
  public static function p4():Bytes return build(4);

  public static function build(number:Int, clampRegrip:Bool = false):Bytes {
    final phases = PressBrake.referencePhaseSpeeds().withWorkingSpeed(BendingCellMotion.WORKING_SPEED_MM_PER_SECOND);
    final part = BendingPartPlan(number, phases);
    final cell = BendingCell(part, Reach1300, 450, 550, number == 3);
    final tool = cell.arm.tool;
    if (tool == null) throw "Bending cell needs its mounted vacuum tool";
    final robot = BendingRobotGeometry(cell.arm);
    // Press members are evaluated through each moving stroke sample; cell fixtures stay fixed.
    final separatelyChecked = [for (member in part.press.components()) "press/" + member.id];
    final extra = BendingHandlingReach.fixtures(cell, cell.baseFromPress.compose(cell.cellFromPress.inverse()),
      separatelyChecked);
    final factory = BendingRobotGripFactory(tool, robot.arm, cell.arm.ready(), cell.baseFromPress,
      BendingVacuumTool.gripFromTcp(), extra, cell.sourceFaceAUp);
    final transfers = BendingTransfers(cell, factory);
    final program = switch part.plan(factory, 100000, cell.sourceFaceAUp, transfers) {
      case Planned(value): value;
      case NoSequence(failures): throw "Bending cell has no checked program: " + [for (failure in failures)
        'after [${failure.completed().join(",")}], bend ${failure.bend}: ${failure.diagnosis.toString()}'].join("; ");
      case SearchLimit(_, reason): throw "Bending cell reach search is incomplete: " + reason.toString();
    };
    final firstGrip = program.steps()[0].grip;
    var pickup = firstGrip;
    if (clampRegrip) {
      var selected = false;
      for (shift in [3.0, -3.0]) {
        if (!selected) {
          final candidate = materia.machine.pressbrake.planning.SheetGrip(firstGrip.wall,
            Vec2(firstGrip.center.x + shift, firstGrip.center.y), firstGrip.faceA, firstGrip.rotation);
          if (factory.checkedGrip(part.sheet, program.steps()[0], candidate) != null) {
            pickup = candidate;
            selected = true;
          }
        }
      }
      if (!selected) throw "No checked source grip is available for the clamp handoff";
    }
    cell.addStock(pickup);
    final tools = materia.machine.robot.RobotScene.robotTools(tool, "arm/tool", null,
      BendingVacuumTool.idealSimulation(tool));
    if (tools.length != 1) throw "Bending cell lost its grouped handling tool";
    // Mission support connectors must exist before the assembly snapshot is exported.
    final mission = BendingMission.generate({
      cell: cell,
      part: part,
      program: program,
      robot: robot,
      factory: factory,
      transfers: transfers,
      channel: tools[0].channel,
      clampPickup: clampRegrip ? pickup : null
    });
    var scene = cell.scene(program);
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [mission],
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(scene);
    return SceneArtifact.encode(scene);
  }

  public static function main():Void {
    final scene = SceneArtifact.decode(preview());
    println('Bending cell generated with ${scene.parts.length} parts');
  }
}
