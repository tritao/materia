package app;

import materia.machine.sim.runtime.SimulatedCameras;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.process.session.MissionPerception;
import materia.process.session.MissionPlayer;
import materia.robot.simulation.SimulationStepObserver;
import materia.spatial.Quat;
import materia.spatial.Vec3;
import std.Int64;
import std.bytes.Bytes;

/**
 * Evidence that the wrist camera measures what is there (machine tending MT13): after the mission solves the camera's
 * mount, how far it is from the CAD mount; after each `measure` look, how far each measured part is from where it
 * really is. Observed on every tick from attachment.
 */
@:access(materia.process.session.MissionPlayer)
@:access(materia.process.session.MissionPerception)
class CameraEvidence implements SimulationStepObserver {
  public private(set) var calibrations = 0;
  /** The solved mount's distance and turn from the CAD mount, metres and radians. */
  public private(set) var extrinsicOffset = Math.NaN;
  public private(set) var extrinsicTurn = Math.NaN;
  public private(set) var registrations = 0;
  /** The largest error of a registered target's position and of its turn, metres and radians. */
  public private(set) var worstTargetPosition = 0.0;
  public private(set) var worstTargetTurn = 0.0;
  public private(set) var measurements = 0;
  /** The largest error of a measured part's position and of its turn, metres and radians. */
  public private(set) var worstPosition = 0.0;
  public private(set) var worstTurn = 0.0;
  public final log:Array<String> = [];

  final mission:MissionPlayer;
  var lastStep = -1;

  public static function attach(simulation:ApplicationSimulation, mission:MissionPlayer):CameraEvidence {
    final physics = @:privateAccess simulation.simulation;
    if (physics == null) throw "Camera evidence needs a running simulation";
    final evidence = CameraEvidence(mission);
    physics.addStepObserver(evidence);
    return evidence;
  }

  public function new(mission:MissionPlayer) this.mission = mission;

  /** With MATERIA_CAMERA_DUMP naming a folder, each look's colour and raw float32 depth frames are written there. */
  function dump(step:Int, camera:String):Void {
    final folder = std.process.Environment.variable("MATERIA_CAMERA_DUMP");
    if (folder == null || folder == "") return;
    final frame = mission.perception.latest(camera + "/" + SimulatedCameras.COLOR);
    final sequence = frame?.sequence ?? Int64.ofInt(0);
    final image = frame?.image;
    if (image == null) return;
    final header = Bytes.ofString('P6\n${image.width} ${image.height}\n255\n');
    final pixels = image.bytes();
    final out = Bytes.alloc(header.length + pixels.length);
    out.blit(0, header, 0, header.length);
    out.blit(header.length, pixels, 0, pixels.length);
    std.fs.Files.write('$folder/look-$step.ppm', out).unwrap();
    // Retain repeated failed/retried looks separately for exact diagnostic replay.
    std.fs.Files.write('$folder/frame-$sequence.ppm', out).unwrap();
    final depth = mission.perception.latest(camera + "/" + SimulatedCameras.DEPTH);
    if (depth != null && depth.image != null) {
      std.fs.Files.write('$folder/look-$step.depth32f', depth.image.bytes()).unwrap();
      std.fs.Files.write('$folder/frame-$sequence.depth32f', depth.image.bytes()).unwrap();
    }
  }

  var failureSeen = false;

  public function afterSimulationStep(_sourceTimestampNs:Int64):Void {
    final index = mission.stepIndex;
    // A failed look's frame shows why.
    if (mission.failure != null && !failureSeen) {
      failureSeen = true;
      final failed = index < mission.mission.steps.length ? mission.mission.steps[index].look : null;
      if (failed != null) dump(index, failed.camera);
    }
    if (mission.failure == null) failureSeen = false;
    if (index == lastStep) return;
    // The step before the current one finished on the previous tick.
    final finished = lastStep;
    lastStep = index;
    if (finished < 0 || finished >= mission.mission.steps.length || mission.failure != null) return;
    final step = mission.mission.steps[finished];
    final view = step.look;
    if (view == null) return;
    dump(finished, view.camera);
    if (step.kind == "solveCamera") {
      final solved = mission.perception.extrinsic(view.camera);
      if (solved == null) return;
      final mount = mission.perception.sensor(view.camera);
      final cad = Vec3(mount.position.get(0), mount.position.get(1), mount.position.get(2));
      final cadTurn = Quat(mount.rotation.get(0),
        mount.rotation.get(1),
        mount.rotation.get(2),
        mount.rotation.get(3));
      calibrations++;
      extrinsicOffset = solved.translation().sub(cad).norm();
      extrinsicTurn = solved.rotation().angularDistance(cadTurn);
      log.push('camera ${view.camera} calibrated ${extrinsicOffset * 1000} mm, $extrinsicTurn rad from its CAD mount');
      return;
    }
    if (view.purpose != "measure" || view.sites == null) return;
    final registered = mission.perception.targets.get(view.target);
    if (registered != null) {
      final truth = mission.handling.designFrame(view.target);
      final position = Vec3(registered.x - truth.x, registered.y - truth.y, registered.z - truth.z).norm();
      final turn = Quat(registered.qx, registered.qy, registered.qz, registered.qw)
        .angularDistance(Quat(truth.qx, truth.qy, truth.qz, truth.qw));
      registrations++;
      worstTargetPosition = Math.max(worstTargetPosition, position);
      worstTargetTurn = Math.max(worstTargetTurn, turn);
      log.push('${view.target} registered ${position * 1000} mm, ${turn * 1000} mrad from where it is');
    }
    for (site in Present.of(view.sites)) {
      final part = site.part;
      if (part == null) continue;
      final measured = mission.perception.measuredPart(part);
      if (measured == null) continue;
      final truth = mission.handling.designFrame(part);
      final position = Vec3(measured.x - truth.x, measured.y - truth.y, measured.z - truth.z).norm();
      var turn = Quat(measured.qx, measured.qy, measured.qz, measured.qw)
        .angularDistance(Quat(truth.qx, truth.qy, truth.qz, truth.qw));
      // A box measured from its top face is the same box turned half a turn about its normal.
      turn = Math.min(turn, Math.abs(Math.PI - turn));
      measurements++;
      worstPosition = Math.max(worstPosition, position);
      worstTurn = Math.max(worstTurn, turn);
      log.push('$part measured ${position * 1000} mm, ${turn * 1000} mrad from where it is; '
        + 'position error [${(measured.x - truth.x) * 1000}, ${(measured.y - truth.y) * 1000}, '
        + '${(measured.z - truth.z) * 1000}] mm');
    }
  }
}
