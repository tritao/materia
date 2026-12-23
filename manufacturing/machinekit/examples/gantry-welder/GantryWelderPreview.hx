import cadkit.modeling.AssemblyState;
import cadkit.modeling.Vector;
import machinekit.assembly.AssemblyPreview;
import machinekit.robot.EndEffectorControls;
import machinekit.robot.RobotScene;
import machinekit.welding.WeldMetal;
import machinekit.welding.WeldingMission;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Whole plate T-joint and tube-frame mission on a five-axis process gantry. */
class GantryWelderPreview {
  public static function cell():Bytes {
    var cell = new GantryWelder();
    cell.check().throwIfErrors();
    var scene = AssemblyPreview.scene(cell, "gantry-welder");
    scene.robotTools = RobotScene.robotTools(cell.tool, "tool", cell.equipment());
    var weldment = cell.weldment();
    var state = new AssemblyState(cell.definition());
    var found = weldment.findIn(cell, cell.solvedPoses(state));
    var arc = EndEffectorControls.derive(cell.tool, "tool").arcs[0];
    var tip = state.worldConnector("tool/" + arc.member, arc.tcpConnector);
    var work = AssemblyFrames.inverse(state.worldPose(weldment.reference));
    var at = AssemblyFrames.transformPoint(work, tip.x, tip.y, tip.z);
    var wire = AssemblyFrames.transformVector(AssemblyFrames.compose(work, tip), 0, 0, 1);
    var home:machinekit.welding.WeldingMission.TorchPlace = {
      position: new Vector(at.x, at.y, at.z),
      wire: new Vector(wire.x, wire.y, wire.z)
    };
    var feeder = cell.feeder;
    var mission = WeldingMission.generate(weldment,
      found,
      {
        diameterMm: feeder.wireDiameterMm,
        depositionEfficiency: feeder.depositionEfficiency,
        maxSpeedMPerMin: feeder.maxSpeedMPerMin
      },
      WeldMetal.carrierOf(cell, weldment),
      scene.metresPerUnit,
      home);
    scene.missions = [{steps: mission.require()}];
    return SceneArtifact.encode(scene);
  }
}

function main():Void {
  var scene = SceneArtifact.decode(GantryWelderPreview.cell());
  var missions = scene.missions;
  if (missions == null || missions.length == 0) throw "Gantry welder preview lost its mission";
  var mission:materia.project.SceneArtifact.SceneArtifactMission = missions[0];
  var seams = 0;
  for (step in mission.steps) {
    var weld:materia.project.SceneArtifact.SceneArtifactWeld = step.weld ?? throw new Exception("Missing weld");
    seams += weld.path.length;
  }
  if (mission.steps.length != 4 || seams != 10) throw "The gantry must weld all ten seams in four runs";
  println("gantry welder: XYZ + CA, four runs, ten CAD-derived seams");
}
