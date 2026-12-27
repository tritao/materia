package app.simulation;

import app.project.ProjectDocumentSession;
import app.project.ProjectSessionBuildContext;
import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneWireCutting;
import motionkit.kinematics.WireSetKinematics;
import processkit.session.AssemblyRobot;
import processkit.session.AssemblyRobot.AssemblyPart;
import processkit.session.SimulationAssemblyParts;
import robotkit.simulation.Simulation;
import robotkit.simulation.SimulationPresentationSnapshot;

typedef WireGuideSample = {
  /** Actual left XYZ followed by right XYZ, world metres. */
  final positions:Array<Float>;
  /** Mean endpoint velocity since the preceding sample, world m/s. */
  final velocities:Array<Float>;
  final time:Float;
  final seconds:Float;
}

private typedef GuideSeat = {
  final part:AssemblyPart;
  final connector:AssemblyFrame;
}

/**
 * Observe physical CAD guide seats, including motion/deflection between a
 * drive's encoder and its comb. Board targets do not determine cut geometry.
 */
class WireGuideObserver {
  final simulation:Simulation;
  final seats:Array<Array<GuideSeat>> = [];
  var lastTime:Float = -1;
  var previous:Array<Array<Float>> = [];
  var cached:Array<WireGuideSample> = [];

  public function new(job:SceneWireCutting, geometry:WireSetKinematics,
      robot:AssemblyRobot, simulation:Simulation, project:ProjectDocumentSession) {
    this.simulation = simulation;
    var definition = project.projectAssemblyDefinition, physical = project.projectPhysical;
    if (definition == null || physical == null) throw "Physical wire guides need their CAD assembly";
    var placement = new AssemblyState(definition, project.projectAssemblyState);
    var coordinates = [for (axis in job.axes) placement.joint(axis) * physical.metresPerUnit];
    var parts = new SimulationAssemblyParts(simulation, [robot], [], new ProjectSessionBuildContext(project));
    for (w in 0...job.wires.length) {
      var wire = job.wires[w], expected = geometry.wires[w].guides(coordinates);
      var pair:Array<GuideSeat> = [];
      var towers = [wire.left, wire.right], wanted = [expected.left, expected.right];
      for (side in 0...2) {
        var mount = towers[side].mount, id = project.assemblySceneId(mount.occurrence);
        var authored = placement.worldConnector(mount.occurrence, mount.connector);
        var point = [
          authored.x * physical.metresPerUnit,
          authored.y * physical.metresPerUnit,
          authored.z * physical.metresPerUnit
        ];
        for (axis in 0...3) {
          if (Math.abs(point[axis] - wanted[side][axis]) > 1e-9)
            throw 'Wire ${wire.id} guide $id/${mount.connector} disagrees with its declared machine geometry';
        }
        pair.push({part: robot.part(id), connector: parts.connectorFrame(id, mount.connector)});
      }
      seats.push(pair);
    }
  }

  public function reset():Void {
    lastTime = -1;
    previous = [];
    cached = [];
  }

  public function sample(time:Float):Array<WireGuideSample> {
    if (!Math.isFinite(time) || time < 0 || time < lastTime)
      throw "Wire guide observation clock moved backwards or is invalid";
    if (time == lastTime) return copy(cached);
    var dt = lastTime < 0 ? 0.0 : time - lastTime;
    var samples:Array<WireGuideSample> = [];
    var observed = positions();
    for (w in 0...seats.length) {
      var pos = observed[w];
      var velocity = [for (i in 0...6) dt > 0 ? (pos[i] - previous[w][i]) / dt : 0.0];
      for (value in pos.concat(velocity)) {
        if (!Math.isFinite(value)) throw "Physical wire guides have a nonfinite observation";
      }
      samples.push({positions: pos, velocities: velocity, time: time, seconds: dt});
    }
    previous = [for (item in samples) item.positions.copy()];
    lastTime = time;
    cached = samples;
    return copy(cached);
  }

  /**
   * Read one captured physics frame for presentation without advancing
   * the cutting observer's time/velocity history or querying a live owner.
   */
  public function presentation(frame:SimulationPresentationSnapshot):Array<Array<Float>> return positions(frame);

  function positions(?frame:SimulationPresentationSnapshot):Array<Array<Float>> {
    return [for (pair in seats) {
      var result:Array<Float> = [];
      for (seat in pair) {
        var pose = if (frame == null) AssemblyRobot.partPose(simulation, seat.part) else {
          var captured = frame.linkPose(seat.part.robotIndex, seat.part.linkIndex);
          if (captured == null) throw "Wire display frame is missing a physical guide link";
          AssemblyRobot.compose({position: captured.position, rotation: captured.rotation}, seat.part.offset);
        };
        result = result.concat(AssemblyRobot.compose(pose, seat.connector).position);
      }
      for (value in result) {
        if (!Math.isFinite(value)) throw "Physical wire guide frame is nonfinite";
      }
      result;
    }];
  }

  static function copy(samples:Array<WireGuideSample>):Array<WireGuideSample> return [
    for (sample in samples) {
      positions: sample.positions.copy(),
      velocities: sample.velocities.copy(),
      time: sample.time,
      seconds: sample.seconds
    }
  ];
}
