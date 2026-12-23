import cadkit.sheetmetal.SheetDefinitionCodec;
import machinekit.milling.MillPanel;
import machinekit.robotics.CobotClass;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.bytes.Bytes;

/** Table handling uses the grip selected with the actual mounted robot at the press. */
class BendingHandlingPreview {
  public static function preview():Bytes {
    var part = new BendingPartPlan(1), cell = new BendingControllers(part, Reach1300, 450, 550);
    if (cell.arm.tool == null) throw "Bending handling needs its mounted tool";
    var robot = new BendingRobotGeometry(cell.arm);
    var sourceFaceAUp = false;
    var rootFromPress = Transform3.from(new Vec3(0, 0.550, -0.450), Quat.identity());
    var factory = new BendingRobotGripFactory(cell.arm.tool, robot.arm, cell.arm.ready(), rootFromPress,
      BendingVacuumTool.gripFromTcp());
    var program = switch part.plan(factory, 100000, sourceFaceAUp) {
      case Planned(value): value;
      case NoSequence(failures): throw "Bending handling has no checked press grip: "
        + [for (failure in failures) failure.diagnosis.toString()].join("; ");
      case SearchLimit(_, reason): throw "Bending handling press search is incomplete: " + reason.toString();
    };
    var step = program.steps()[0], grip = step.grip;
    if (!step.flip) throw "The face-B-up source must charge its first flip into the press";
    if (grip.faceA) throw "The face-B-up pickup requires a supported face-B press grip";
    // Present the selected stock face upward rather than changing its accepted press grip.
    var stockRotation = sourceFaceAUp ? Quat.identity() : Quat.fromAxisAngle(new Vec3(1, 0, 0), Math.PI);
    var stockTable = new MillPanel(300, 300, 800), outfeedTable = new MillPanel(300, 300, 800);
    var stockTablePose = AssemblyFrames.translation(-600, -600, 0);
    var outfeedTablePose = AssemblyFrames.translation(900, -600, 0);
    var stockSeat = AssemblyFrames.translation(-50, 100, stockTable.height);
    var outfeedSeat = AssemblyFrames.translation(50, 100, outfeedTable.height);
    cell.addComponent("stockTable", stockTable, stockTablePose);
    cell.addComponent("outfeedTable", outfeedTable, outfeedTablePose);
    cell.addMemberConnector("outfeedTable", "seat", outfeedSeat);
    var stockFrame = AssemblyFrames.compose(stockTablePose, stockSeat);
    var stock = Transform3.from(new Vec3(stockFrame.x * 0.001, stockFrame.y * 0.001, stockFrame.z * 0.001),
      stockRotation);
    var st = stock.translation();
    cell.addComponent("blank", new BendingBlank(part.sheet), {
      x: st.x * 1000,
      y: st.y * 1000,
      z: st.z * 1000,
      qx: stockRotation.x,
      qy: stockRotation.y,
      qz: stockRotation.z,
      qw: stockRotation.w
    });
    var location = part.sheet.evaluate(part.sheet.flat()).wall(grip.wall).compose(grip.localFrame(part.sheet));
    var plane = location.plane, x = plane.xDirection, y = plane.yDirection, z = plane.normal, p = plane.origin;
    var local = Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]))
      .compose(BendingVacuumTool.gripFromTcp());
    var lt = local.translation(), lr = local.rotation();
    cell.addMemberConnector("blank", "grasp", {
      x: lt.x * 1000,
      y: lt.y * 1000,
      z: lt.z * 1000,
      qx: lr.x,
      qy: lr.y,
      qz: lr.z,
      qw: lr.w
    });
    var orientation = rootFromPress.compose(stock).compose(local).rotation();
    var landingFrame = AssemblyFrames.compose(outfeedTablePose, outfeedSeat);
    var landing = Transform3.from(new Vec3(landingFrame.x * 0.001, landingFrame.y * 0.001, landingFrame.z * 0.001),
      stockRotation);
    var landingApproach = rootFromPress.compose(landing).compose(local).translation().add(new Vec3(0, 0, 0.100));
    var ready = cell.arm.ready();
    var fixtures = BendingHandlingReach.fixtures(cell, rootFromPress);
    var approach = BendingHandlingReach.solve(robot.arm, ready, Transform3.from(landingApproach, orientation),
      rootFromPress, fixtures, part.sheet, local);

    var scene = cell.scene(program);
    var robotTools = scene.robotTools;
    if (robotTools == null || robotTools.length != 1) throw "Bending handling lost its grouped tool";
    var activeTool = robotTools[0];
    scene = {
      sheets: [{
        occurrence: "blank",
        graph: SheetDefinitionCodec.describe(part.sheet),
        initialAngles: [],
        maximumErrorMm: 0.05
      }],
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
