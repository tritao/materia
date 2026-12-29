package materia.machine.testing;

import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.robot.EndEffectorControls;
import materia.machine.robot.RobotScene;
import materia.machine.welding.WeldMetal;
import materia.machine.welding.WeldSeams;
import materia.machine.welding.WeldingMission;
import materia.machine.welding.WeldingMission.TorchPlace;
import materia.machine.welding.WeldingMission.WeldAccess;
import materia.machine.welding.WeldingRecipe;
import materia.machine.welding.Weldment;
import materia.machine.welding.Weldment.WeldmentSeams;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;

/** Scene artifact fixture for the fixed MIG robot welding cell. */
class RobotWelderPreviewFixture {
  public static inline final ASSEMBLY_ID:String = "robot-welder";
  public static inline final TOOL_PREFIX:String = "arm/tool";
  public static inline final WELD_SEAM:String = "work/basePlate:block:box.+z|work/upright:block:box.+y";
  public static final JOINTS:Array<String> = ["arm/j1", "arm/j2", "arm/j3", "arm/j4", "arm/j5", "arm/j6"];

  public static function cell():Bytes return encode(WeldingCellFixture(),
    (cell, scene) -> mission(cell, scene.metresPerUnit).require());

  public static function seamCell():Bytes return encode(WeldingCellFixture(),
    (cell, scene) -> [weldStep(cell, scene.metresPerUnit)]);

  public static function wovenCell():Bytes return encode(WeldingCellFixture(),
    (cell, scene) -> [weldStep(cell, scene.metresPerUnit, null, 7)]);

  public static function multipassCell():Bytes return encode(WeldingCellFixture(),
    (cell, scene) -> [weldStep(cell, scene.metresPerUnit, null, 10)]);

  public static function postCell():Bytes return encode(WeldingCellFixture(),
    (cell, scene) -> [postStep(cell, scene.metresPerUnit)]);

  static function encode(cell:WeldingCellFixture,
      steps:(WeldingCellFixture,
    SceneArtifactData) -> Array<materia.project.SceneArtifact.SceneArtifactMissionStep>):Bytes {
    var scene = AssemblyPreview.scene(cell, ASSEMBLY_ID);
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: readyState(cell).record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: [{steps: steps(cell, scene)}],
      robotTools: RobotScene.robotTools(cell.arm.tool, TOOL_PREFIX, cell.equipment()),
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

  public static function wireOf(cell:WeldingCellFixture):materia.machine.welding.WeldingRecipe.RecipeWire return {
    diameterMm: cell.feeder.wireDiameterMm,
    depositionEfficiency: cell.feeder.depositionEfficiency,
    maxSpeedMPerMin: cell.feeder.maxSpeedMPerMin
  };

  public static function pose(state:AssemblyState, angles:Array<Float>):Void {
    for (i in 0...JOINTS.length) state.setJoint(JOINTS[i], angles[i]);
    state.forwardKinematics();
  }

  public static function readyState(cell:WeldingCellFixture):AssemblyState {
    final model = AssemblyModel("mm");
    cell.addTo(model, "");
    final state = AssemblyState(model.definition(ASSEMBLY_ID));
    pose(state, cell.readyPose());
    return state;
  }

  public static function seamsOf(cell:WeldingCellFixture,
      ?weldment:Weldment):WeldmentSeams return (weldment ?? cell.weldment()).findIn(cell,
    cell.solvedPoses(readyState(cell)));

  public static function readyPlace(cell:WeldingCellFixture):TorchPlace {
    final state = readyState(cell);
    final arc = EndEffectorControls.derive(cell.arm.tool, TOOL_PREFIX).arcs[0];
    final tip = state.worldConnector(TOOL_PREFIX + "/" + arc.member, arc.tcpConnector);
    final work = AssemblyFrames.inverse(state.worldPose(cell.weldment().reference));
    final at = AssemblyFrames.transformPoint(work, tip.x, tip.y, tip.z);
    final wire = AssemblyFrames.transformVector(AssemblyFrames.compose(work, tip), 0, 0, 1);
    return {position: Vector(at.x, at.y, at.z), wire: Vector(wire.x, wire.y, wire.z)};
  }

  public static function mission(cell:WeldingCellFixture,
      metresPerUnit:Float, ?access:WeldAccess, ?declared:Weldment):WeldingMission {
    final weldment = declared ?? cell.weldment();
    return WeldingMission.generate(weldment,
      seamsOf(cell, weldment),
      wireOf(cell),
      WeldMetal.carrierOf(cell, weldment),
      metresPerUnit,
      readyPlace(cell),
      access);
  }

  public static function weldStep(cell:WeldingCellFixture,
      metresPerUnit:Float, ?name:String, ?leg:Float):materia.project.SceneArtifact.SceneArtifactMissionStep {
    final wanted = name ?? WELD_SEAM;
    final found = [for (item in seamsOf(cell).require()) if (item.name() == wanted) item];
    if (found.length != 1) throw 'The cell has no seam "$wanted"';
    final weldment = cell.weldment();
    final seam = leg == null ? found[0] : found[0].configured(leg);
    return WeldingRecipe.passStep(seam.legSize,
      wireOf(cell),
      [seam],
      weldment.reference,
      WeldMetal.carrierOf(cell, weldment),
      metresPerUnit);
  }

  public static function postStep(cell:WeldingCellFixture,
      metresPerUnit:Float, post:Int = 0):materia.project.SceneArtifact.SceneArtifactMissionStep {
    final loops = [for (chain in WeldSeams.chains(seamsOf(cell).require())) if (chain.closed) chain];
    if (post >= loops.length) throw 'The cell has ${loops.length} posts to weld, not ${post + 1}';
    final seams = loops[post].seams;
    final weldment = cell.weldment();
    return WeldingRecipe.fillet(seams[0].legSize, wireOf(cell)).step(seams,
      weldment.reference,
      WeldMetal.carrierOf(cell, weldment),
      metresPerUnit);
  }
}
