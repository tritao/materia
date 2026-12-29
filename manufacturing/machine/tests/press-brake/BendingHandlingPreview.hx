import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.sheetmetal.SheetDefinitionCodec;
import materia.cad.sheetmetal.ir.SheetBendingArtifact;
import materia.machine.milling.MillPanel;
import materia.machine.robotics.CobotClass;
import materia.project.SceneArtifact;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.bytes.Bytes;

/** Table handling uses the grip selected with the actual mounted robot at the press. */
class BendingHandlingPreview {
  public static function preview():Bytes {
    final part = BendingPartPlan(1);
    final cell = BendingControllers(part, Reach1300, 450, 550);
    if (cell.arm.tool == null) throw "Bending handling needs its mounted tool";
    final robot = BendingRobotGeometry(cell.arm);
    final sourceFaceAUp = false;
    final rootFromPress = Transform3.from(Vec3(0, 0.550, -0.450), Quat.identity());
    final factory = BendingRobotGripFactory(cell.arm.tool, robot.arm, cell.arm.ready(), rootFromPress,
      BendingVacuumTool.gripFromTcp());
    final program = switch part.plan(factory, 100000, sourceFaceAUp) {
      case Planned(value): value;
      case NoSequence(failures): throw "Bending handling has no checked press grip: "
        + [for (failure in failures) failure.diagnosis.toString()].join("; ");
      case SearchLimit(_, reason): throw "Bending handling press search is incomplete: " + reason.toString();
    };
    final step = program.steps()[0];
    final grip = step.grip;
    if (!step.flip) throw "The face-B-up source must charge its first flip into the press";
    if (grip.faceA) throw "The face-B-up pickup requires a supported face-B press grip";
    // Present the selected stock face upward rather than changing its accepted press grip.
    final stockRotation = sourceFaceAUp ? Quat.identity() : Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI);
    final stockTable = MillPanel(300, 300, 800);
    final outfeedTable = MillPanel(300, 300, 800);
    final stockTablePose = AssemblyFrames.translation(-600, -600, 0);
    final outfeedTablePose = AssemblyFrames.translation(900, -600, 0);
    final stockSeat = AssemblyFrames.translation(-50, 100, stockTable.height);
    final outfeedSeat = AssemblyFrames.translation(50, 100, outfeedTable.height);
    cell.addComponent("stockTable", stockTable, stockTablePose);
    cell.addComponent("outfeedTable", outfeedTable, outfeedTablePose);
    cell.addMemberConnector("outfeedTable", "seat", outfeedSeat);
    final stockFrame = AssemblyFrames.compose(stockTablePose, stockSeat);
    final stock = Transform3.from(Vec3(stockFrame.x * 0.001, stockFrame.y * 0.001, stockFrame.z * 0.001),
      stockRotation);
    final st = stock.translation();
    cell.addComponent("blank", BendingBlank(part.sheet), AssemblyFrame(st.x * 1000, st.y * 1000, st.z * 1000,
      stockRotation.x, stockRotation.y, stockRotation.z, stockRotation.w));
    final location = part.sheet.evaluate(part.sheet.flat()).wall(grip.wall).compose(grip.localFrame(part.sheet));
    final plane = location.plane;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    final p = plane.origin;
    final local = Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]))
      .compose(BendingVacuumTool.gripFromTcp());
    final lt = local.translation();
    final lr = local.rotation();
    cell.addMemberConnector("blank", "grasp",
      AssemblyFrame(lt.x * 1000, lt.y * 1000, lt.z * 1000, lr.x, lr.y, lr.z, lr.w));
    final orientation = rootFromPress.compose(stock).compose(local).rotation();
    final landingFrame = AssemblyFrames.compose(outfeedTablePose, outfeedSeat);
    final landing = Transform3.from(Vec3(landingFrame.x * 0.001, landingFrame.y * 0.001, landingFrame.z * 0.001),
      stockRotation);
    final landingApproach = rootFromPress.compose(landing).compose(local).translation().add(Vec3(0, 0, 0.100));
    final ready = cell.arm.ready();
    final fixtures = BendingHandlingReach.fixtures(cell, rootFromPress);
    final approach = BendingHandlingReach.solve(robot.arm, ready, Transform3.from(landingApproach, orientation),
      rootFromPress, fixtures, {
        sheet: part.sheet,
        blankFromTool: local
      });

    var scene = cell.scene(program);
    final robotTools = scene.robotTools;
    if (robotTools == null || robotTools.length != 1) throw "Bending handling lost its grouped tool";
    final activeTool = robotTools[0];
    scene = {
      extensions: [SheetBendingArtifact.stockExtension([{
        occurrence: "blank",
        graph: SheetDefinitionCodec.describe(part.sheet),
        initialAngles: [],
        maximumErrorMm: 0.05
      }])],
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
      missions: [{
        controllerId: "robotController",
        steps: [
          {
            kind: "pick",
            tool: activeTool.channel,
            at: {occurrence: "blank", connector: "grasp"},
            toolRotation: [orientation.x, orientation.y, orientation.z, orientation.w],
            approachAxis: [0.0, 0.0, 1.0],
            approachDistance: 0.100,
            timeoutSeconds: 90.0
          },
          {
            kind: "moveJoints",
            at: activeTool.contact,
            joints: [for (index in 0...ready.length) {joint: 'arm/j${index + 1}', position: ready[index]}],
            timeoutSeconds: 90.0
          },
          {
            kind: "moveVia",
            at: activeTool.contact,
            poses: [{joints: [for (index in 0...approach.length) {joint: 'arm/j${index + 1}',
              position: approach[index]}]}],
            timeoutSeconds: 90.0
          },
          {
            kind: "place",
            tool: activeTool.channel,
            at: {occurrence: "outfeedTable", connector: "seat"},
            toolRotation: [orientation.x, orientation.y, orientation.z, orientation.w],
            approachAxis: [0.0, 0.0, 1.0],
            approachDistance: 0.100,
            timeoutSeconds: 90.0
          }
        ]
      }],
      robotTools: robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: {dynamicParts: ["blank"], motions: []},
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    SceneArtifact.assignToolControllers(scene);
    return SceneArtifact.encode(scene);
  }

  public static function main():Void trace('Bending handling probe: ${SceneArtifact.decode(preview()).parts.length} parts');
}
