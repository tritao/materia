import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyPreview;
import machinekit.robot.RobotScene;
import machinekit.welding.WeldMetal;
import machinekit.welding.WeldingRecipe;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Coordinated process mode: the torch welds farther than twice the arm's reach. */
class TrackWelderPreview {
  public static function cell():Bytes {
    var cell = new TrackWelder();
    cell.check().throwIfErrors();
    var scene = AssemblyPreview.scene(cell, "track-welder");
    var robotTools = RobotScene.robotTools(cell.arm.tool, "arm/tool", cell.equipment());
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Track welder preview has no assembly definition";
    var state = new AssemblyState(definition);
    var ready = [0.0, 0.25, Math.PI / 2 - 1.4, 0.0, Math.PI - 0.25 - 1.4, 0.0];
    for (i in 0...ready.length) state.setJoint("arm/" + cell.arm.specs[i].id, ready[i]);
    state.forwardKinematics();
    var weldment = cell.weldment();
    var found = weldment.findIn(cell, cell.solvedPoses(state)).require();
    var seams = [for (seam in found) if (seam.name() == "work/basePlate:block:box.+z|work/upright:block:box.+y") seam];
    if (seams.length != 1) throw "The long T-joint must have one near-side seam";
    var feeder = cell.feeder;
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: state.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [{steps: [WeldingRecipe.passStep(5,
        {
          diameterMm: feeder.wireDiameterMm,
          depositionEfficiency: feeder.depositionEfficiency,
          maxSpeedMPerMin: feeder.maxSpeedMPerMin
        },
        seams,
        weldment.reference,
        WeldMetal.carrierOf(cell, weldment),
        scene.metresPerUnit)]}],
      robotTools: robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }
}
