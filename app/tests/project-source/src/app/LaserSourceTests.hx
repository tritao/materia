package app;

import app.Present;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.machine.artifacts.MachineArtifacts;
import materia.process.SceneArtifactWelding.SceneArtifactWeld;
import materia.process.WeldingArtifact;
import materia.machine.sim.ui.SensorConfiguration;
import app.project.ProjectDocumentSession;
import materia.machine.sim.ui.ApplicationSimulation;
import haxeon.gpu.Renderer;
import haxeon.gpu.SurfaceOptions;
import haxeon.platform.app.Runtime;
import haxeon.platform.window.WindowOptions;
import materia.machine.process.perception.LaserProfileSessionProvider;
import materia.machine.process.perception.SimulatedLaserProfiles;
import materia.process.perception.LaserSeamTracker.LaserProfileCapture;
import materia.process.session.AssemblyRobot;
import materia.process.session.MissionPlayer;
import materia.process.session.MissionSessionProvider;
import materia.process.session.SimulatedToolsSessionProvider;
import materia.process.session.WeldBeads;
import materia.project.CanonicalJson;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.robot.world.RobotWorld;
import materia.sensor.render.SceneLaserProfiler;
import materia.sensor.render.SceneLaserProfiler.LaserCaptureStamp;
import materia.sensor.render.SceneLaserSource;
import nativekit.ffi.NativeKitTypes.WindowKind;
import materia.scene.SceneRenderer;
import materia.scene.SceneSnapshot;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.bytes.Bytes;
import std.fs.Files;
import std.json.Json;

private typedef RecordedLaserDepth = {sequence:Int, depth:Bytes, camera:Array<Float>};

/** Keep the actual depth inputs of recent captures for a rejected-packet replay. */
private class RecordedLaserProfiler extends SceneLaserProfiler {
  final records:Array<RecordedLaserDepth> = [];

  public function new(sensor:SceneLaserProfiler) super(sensor.profiler.calibration, sensor.sceneUnitsPerMeter);

  override public function capture(renderer:SceneRenderer,
      snapshot:SceneSnapshot,
      cameraWorld:Transform,
      stamp:LaserCaptureStamp,
      ?captureView:SceneView):materia.sensor.laser.LaserProfile {
    final c = profiler.calibration;
    final view = captureView ?? SceneView();
    view.setViewProjection(viewProjection(cameraWorld));
    final depth = renderer.captureDepth(snapshot, view, c.width, c.height);
    final profile = profiler.observe(depth, stamp.frame, stamp.sequence, stamp.captureTime, stamp.deliveryTime,
      stamp.clock);
    records.push({sequence: stamp.sequence, depth: depth, camera: [for (index in 0...16) cameraWorld.element(index)]});
    if (records.length > 8) records.shift();
    return profile;
  }

  public function recorded(sequence:Int):RecordedLaserDepth {
    for (record in records) {
      if (record.sequence == sequence) return record;
    }
    throw "Rejected laser packet has no matching raw capture";
  }
}

/** Real-GPU sensor lifecycle and optional first-seam execution against the CAD cell. */
@:access(materia.process.session.MissionPlayer)
@:access(materia.process.TrackedWeldingRunner)
@:access(materia.process.perception.LaserSeamTracker)
@:access(materia.machine.process.perception.SimulatedLaserProfiles)
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.sensor.render.SceneLaserSource)
class LaserSourceTests {
  /** Preserve the actual rejected capture, rather than replaying synthetic
   * nominal profiles to diagnose a six-axis optical correspondence failure. */
  static function recordFailure(root:String, mission:MissionPlayer, host:SimulatedLaserProfiles):Void {
    try {
      final tracked = mission.welding?.tracked;
      if (tracked == null) return;
      final capture = tracked.tracking.tracker.latest;
      final problem = tracked.problem;
      if (capture == null || problem == null) return;
      function vector(value:Vec3):Array<Float> return [value.x, value.y, value.z];
      final camera = capture.captureToWork;
      final rotation = camera.rotation();
      final c = capture.calibration;
      final source = host.sources.get(capture.profile.frame);
      if (source == null || !(source.sensor is RecordedLaserProfiler))
        throw "Rejected packet lost its recorded source";
      final recorded = cast(source.sensor, RecordedLaserProfiler).recorded(capture.profile.sequence);
      final depthPath = root + "/app/build/p5-cad-laser-depth.bin";
      materia.project.FileAccess.write(depthPath, recorded.depth);
      final data = {format: "materia.laser-diagnostic",
        version: 1,
        rawDepth: depthPath,
        renderCamera: recorded.camera,
        failure: mission.failure,
        distance: tracked.distance,
        runIndex: tracked.runIndex,
        runCount: tracked.runCount,
        frame: capture.workFrame,
        sequence: capture.profile.sequence,
        captureTime: capture.profile.captureTime,
        deliveryTime: capture.profile.deliveryTime,
        clock: capture.profile.clock,
        cameraPosition: vector(camera.translation()),
        cameraRotation: [rotation.x, rotation.y, rotation.z, rotation.w],
        calibration: {
          width: c.width,
          height: c.height,
          fovY: c.fovY,
          nearMeters: c.nearMeters,
          farMeters: c.farMeters,
          maxSurfaceStepMeters: c.maxSurfaceStepMeters,
          normal: [c.normal.x, c.normal.y, c.normal.z],
          axis: [c.axis.x, c.axis.y, c.axis.z],
          offset: c.offsetMeters
        },
        points: [for (point in capture.profile.points) [point.x, point.y, point.z]],
        segments: [for (segment in problem.plan.segments) {
          final prior:materia.process.WeldJointGeometry = Present.of(segment.joint);
          {
            name: segment.name,
            start: vector(prior.start),
            stop: vector(prior.stop),
            faceA: vector(prior.faceA),
            faceB: vector(prior.faceB)
          };
        }]};
      final path = root + "/app/build/p5-cad-laser-failure.json";
      materia.project.FileAccess.writeText(path, Json.print(CanonicalJson.toJsonValue(data)));
      println('Rejected CAD laser capture recorded: $path');
    } catch (error:Exception) println('Could not record rejected CAD laser capture: ${error}');
  }

  public static function run(root:String):Void {
    final runtime = Runtime.start();
    final options = WindowOptions(64, 64) {title = "Laser source test", kind = WindowKind.Normal};
    final window = runtime.createWindow(options);
    final surface = window.createSurface(SurfaceOptions.forGpu(64, 64));
    var ready = false;
    final subscription = surface.onReady(() -> ready = true);
    final deadline = std.time.Clock.unixTime() + 5;
    while (!ready && std.time.Clock.unixTime() < deadline) runtime.events.poll();
    if (!ready) throw "Laser source GPU surface did not become ready";
    final gpu = Renderer.create(surface).unwrap();
    final session = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    // Both cases are registered as physical checks.
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    simulation.laserRendererFactory = () -> SceneRenderer.create(gpu.nativeHandle());
    defer {
      simulation.dispose();
      session.dispose();
      subscription.dispose();
      gpu.dispose();
      surface.dispose();
      runtime.dispose();
    }
    final diagnosticProject = std.process.Environment.variable("LASER_WELD_PROJECT");
    // The sensor's lifecycle needs one checked station carrying the CAD-mounted laser, not the whole weldment's station
    // cover; `laser-weld` is the case that welds the tracked production mission.
    final welding = std.process.Environment.variable("PROJECT_SOURCE_ONLY") == "laser-weld";
    var manifest:Null<String> = null;
    final generated = if (diagnosticProject != null) {
      manifest = Files.canonical(diagnosticProject).unwrap().toString();
      MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
    } else if (welding) {
      RobotWelderSceneFixture.loadMobileTracked();
    } else {
      manifest = Files.canonical(root + "/manufacturing/machine/tests/station-views/materia.optical.project.hxon")
        .unwrap().toString();
      MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
    };
    session.openGeneratedProject(generated, manifest);
    if (!simulation.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
      throw Present.of(simulation.error);
    }
    final mission:MissionPlayer = Present.of(MissionSessionProvider.player(simulation));
    final host:SimulatedLaserProfiles = LaserProfileSessionProvider.host(simulation)
      ?? throw "Tracked mobile cell did not attach its rendered source";
    final sensors = [
      for (sensor in materia.machine.sim.ui.MachineArtifactState.existing(session)?.robotSensors ?? [])
        if (sensor.kind == "laser") sensor
    ];
    if (sensors.length != 1) throw "Tracked cell did not export one laser source";
    final id = sensors[0].id;
    final original = host.sources.get(id);
    if (original == null) throw "CAD laser diagnostic has no configured source";
    host.sources.set(id,
      SceneLaserSource(RecordedLaserProfiler(original.sensor),
      original.frame,
      original.clock,
      1 / original.periodSeconds,
      original.latencySeconds));
    final stream = host.acquire(id);
    function receive():LaserProfileCapture {
      final end = Present.of(simulation.activeSession()).simulationTime() + 30;
      while (Present.of(simulation.activeSession()).simulationTime() < end) {
        simulation.step();
        if (host.failure != null) throw 'Application laser capture failed: ${host.failure}';
        if (mission.failure != null) throw mission.failure;
        final observation = host.latestObservation(id, "map", Transform3.identity());
        if (observation != null) return observation;
      }
      throw "Application rendered source never delivered an observation";
    }
    if (host.latestObservation(id, "map", Transform3.identity()) != null)
      throw "An unstepped laser source already has a delivered observation";
    final first = receive();
    if (first.profile.sequence < 1 || first.profile.clock == "unspecified"
      || first.profile.deliveryTime - first.profile.captureTime < 0.019999) {
      throw "Application laser observation lost its source stamps or latency";
    }
    final sequence = first.profile.sequence;
    final viewer = host.acquire(id);
    stream.dispose();
    stream.dispose();
    if (host.latestObservation(id, "map", Transform3.identity()) == null)
      throw "Releasing one subscriber cancelled another optical consumer";
    for (_ in 0...10) simulation.step();
    final later = host.observation(id, "map", Transform3.identity());
    if (later.profile.sequence <= sequence || later.profile.captureTime <= first.profile.captureTime)
      throw "Application laser observations did not advance with simulation time";
    // The arm starts folded clear of the work, where an empty profile is right. The mission then carries the sheet onto it.
    var seen = later.profile.points.length;
    if (!welding) {
      final end = Present.of(simulation.activeSession()).simulationTime() + 60;
      while (seen == 0
        && Present.of(simulation.activeSession()).simulationTime() < end) {
        seen = receive().profile.points.length;
      }
      if (seen == 0) throw "Application rendered source never saw the work";
    }
    viewer.dispose();
    if (host.latestObservation(id, "map", Transform3.identity()) != null)
      throw "Released optical source retained a delivered observation";
    if (welding) {
      final wholeMission = std.process.Environment.variable("LASER_WELD_FULL") == "1";
      final missions = generated.missions;
      if (missions == null || missions.length == 0) throw "Tracked CAD project has no mission";
      final authored = missions[0];
      var firstWeld = -1;
      for (index in 0...authored.steps.length) {
        if (firstWeld < 0
          && authored.steps[index].kind == "weld") {
          firstWeld = index;
        }
      }
      if (firstWeld < 0) throw "Tracked CAD mission has no weld";
      final limit = Present.of(simulation.activeSession()).simulationTime() + (wholeMission ? 3000 : 1500);
      var lastPhase = "";
      var lastDistanceBucket = -1;
      var tipSamples = 0;
      var maxTipError = 0.0;
      final measuredBeads:WeldBeads = Present.of(MissionSessionProvider.beads(simulation));
      final welder:materia.process.simulation.SimulatedWelder =
        Present.of(SimulatedToolsSessionProvider.welder(simulation));
      final scenario = std.process.Environment.variable("LASER_WELD_FAULT");
      if (scenario != null && (switch scenario {
        case "missing" | "stale" | "arc-loss" | "crater-dropout" | "offset" | "noise": false;
        default: true;
      })) {
        throw 'Unknown CAD laser fault scenario "$scenario"';
      }
      var injected = false;
      var restoreSupply = false;
      var expectedStopped = false;
      var noisySequence = -1;
      var faultRunner:Null<materia.process.TrackedWeldingRunner> = null;
      while ((diagnosticProject == null && !wholeMission ? mission.stepIndex <= firstWeld : !mission.finished)
        && !mission.finished && Present.of(simulation.activeSession()).simulationTime() < limit) {
        if (injected && scenario == "noise") {
          final packet = host.latest.get(id);
          final source = host.sources.get(id);
          if (packet != null && source != null && packet.profile.sequence > noisySequence) {
            final c = source.sensor.profiler.calibration;
            final n = c.normal;
            final u = c.axis;
            final vx = n.y * u.z - n.z * u.y;
            final vy = n.z * u.x - n.x * u.z;
            final vz = n.x * u.y - n.y * u.x;
            final measured = packet.profile;
            final samples = measured.points;
            final points:Array<materia.sensor.laser.LaserProfile.LaserPoint> = [];
            for (index in 0...samples.length) {
              final p = samples[index];
              final noise = 0.00002 * Math.sin(index * 3.7 + measured.sequence);
              points.push(materia.sensor.laser.LaserProfile.LaserPoint(p.x + noise * vx, p.y + noise * vy,
                p.z + noise * vz));
            }
            final noisy = materia.sensor.laser.LaserProfile(measured.frame,
              measured.sequence,
              measured.captureTime,
              measured.deliveryTime,
              measured.clock,
              points);
            host.latest.set(id, materia.sensor.laser.LaserDeliveryQueue.LaserDeliverySample(noisy, packet.context));
            noisySequence = measured.sequence;
          }
        }
        simulation.step();
        if (restoreSupply) {
          welder.supplyReady = true;
          restoreSupply = false;
        }
        if (host.failure != null) throw host.failure;
        final failure = mission.failure;
        if (failure != null) {
          if (injected && (scenario == "missing" || scenario == "stale" || scenario == "noise")) {
            final expected = scenario == "missing" ? "Missing fresh laser" : "Stale laser";
            final qualityStop = failure.contains("Measured laser root fit uncertainty")
              || failure.contains("Ambiguous measured laser")
              || failure.contains("Measured laser faces do not match");
            if (scenario == "noise" ? !qualityStop : !failure.contains(expected))
              throw 'Wrong CAD optical stop reason: $failure';
            for (_ in 0...50) simulation.step();
            if (welder.reading().arc || faultRunner == null || !faultRunner.tracking.atRest())
              throw "CAD optical fault did not end with the arc off and observed native rest";
            if (maxTipError >= 0.0001) throw "Noisy CAD tracking accepted excessive tip error before stopping";
            println('Application tracked CAD $scenario: controlled arc-off stop and observed rest passed');
            expectedStopped = true;
            break;
          }
          recordFailure(root, mission, host);
          throw 'Tracked CAD welding failed at ${Present.of(simulation.activeSession()).simulationTime()} s: ${mission.failure}';
        }
        final report = mission.planReport();
        if (report != lastPhase && mission.weldingStep() >= 0) {
          println(report);
          lastPhase = report;
        }
        final tracked = mission.welding?.tracked;
        if (tracked != null && tracked.phaseName() == "Depositing") {
          final bucket = (tracked.distance * 100).toInt();
          if (bucket != lastDistanceBucket) {
            println('CAD tracked progress: step ${mission.weldingStep()}, ${tracked.distance * 1000} mm, ${Present.of(simulation.activeSession()).simulationTime()} s');
            lastDistanceBucket = bucket;
          }
        }
        if (!injected && scenario == "offset" && tracked != null && tracked.phaseName() == "Approaching") {
          final weld:SceneArtifactWeld = Present.of(WeldingArtifact.weld(authored.steps[firstWeld]));
          final frame:String = Present.of(weld.frame);
          final parts = frame.split("/");
          parts.pop();
          final prefix = "project:" + parts.join("/") + "/";
          final reference = measuredBeads.referenceOf(firstWeld);
          final rot = reference.rotation();
          final shift = AssemblyRobot.rotate([rot.x, rot.y, rot.z, rot.w],
            measuredBeads.beadOf(firstWeld).beads[0].normalB);
          var moved = 0;
          final plant:materia.robot.simulation.Simulation = Present.of(simulation.simulation);
          for (record in simulation.simulatedObjects) {
            if (record.id.startsWith(prefix)) {
              final p = plant.objectPose(record.object);
              record.object.setPoseForNextTick(Transform3(p.x + 0.001 * shift[0],
                p.y + 0.001 * shift[1],
                p.z + 0.001 * shift[2],
                p.qx,
                p.qy,
                p.qz,
                p.qw));
              moved++;
            }
          }
          if (moved == 0) throw "CAD offset scenario did not move its work assembly";
          injected = true;
          println('CAD optical offset: $moved work bodies moved 1 mm after contact registration');
        }
        if (!injected && tracked != null && welder.reading().arc) {
          final selected = tracked.problem;
          final due = scenario == "crater-dropout" ? tracked.phaseName() == "Crater" : selected != null
            && tracked.phaseName() == "Depositing" && tracked.distance >= selected.fullSeamLength / 2;
          if (scenario != null && due) {
            injected = true;
            faultRunner = tracked;
            if (scenario == "missing" || scenario == "stale") {
              final source = host.sources.get(id);
              if (source == null) throw "CAD optical fault lost its configured source";
              source.clear();
              source.nextCapture = Present.of(simulation.activeSession()).simulationTime() + 60;
              if (scenario == "missing") host.latest.remove(id);
            } else if (scenario != "noise") {
              welder.supplyReady = false;
              restoreSupply = true;
            }
          }
        }
        if (tracked != null && welder.reading().arc
          && (switch tracked.phaseName() {
            case "Igniting" | "Depositing" | "Crater": true;
            default: false;
          })) {
          // This is an independent plant witness, never an estimator input.
          final tip = measuredBeads.toFrame(mission.weldingStep(), welder.tip());
          var nearest = Math.POSITIVE_INFINITY;
          for (bead in measuredBeads.beadOf(mission.weldingStep()).beads) {
            final relative = [for (axis in 0...3) tip[axis] - bead.start[axis]];
            var along = 0.0;
            for (axis in 0...3) along += relative[axis] * bead.tangent[axis];
            if (along < -0.002 || along > bead.length + 0.002) continue;
            var squared = 0.0;
            for (axis in 0...3) {
              final value = relative[axis] - along * bead.tangent[axis];
              squared += value * value;
            }
            nearest = Math.min(nearest, Math.sqrt(squared));
          }
          maxTipError = Math.max(maxTipError, nearest);
          tipSamples++;
        }
      }
      if (!expectedStopped) {
        if (scenario != null && !injected) throw 'CAD fault scenario "$scenario" never reached its injection point';
        if (scenario == "arc-loss" && mission.weldRestarts() != 1)
          throw "CAD arc loss did not produce exactly one restart";
        if (scenario == "crater-dropout" && mission.weldRestarts() != 0)
          throw "CAD crater dropout restarted the completed seam";
        if (mission.stepIndex <= firstWeld) throw "Tracked CAD welding did not complete its first seam";
        if ((diagnosticProject != null || wholeMission) && !mission.finished)
          throw "Tracked CAD mission did not complete its checked stow";
        final beads:WeldBeads = Present.of(MissionSessionProvider.beads(simulation));
        var checked = 0;
        final completedSteps:Map<Int, Bool> = Map();
        for (entry in beads.beads) {
          if (wholeMission || entry.step == firstWeld) {
            checked++;
            completedSteps.set(entry.step, true);
            final leg = entry.bead.meanLeg(0.3, 0.7);
            final extent = entry.bead.extent();
            if (Math.abs(leg - entry.weld.legSize) > 0.0005 || Math.abs(extent - entry.bead.length) > 0.002
              || entry.bead.gaps() > 0) {
              throw 'Tracked CAD bead failed: leg ${leg * 1000} mm, extent ${extent * 1000} mm, gaps ${entry.bead.gaps()}';
            }
            println('Tracked CAD bead: leg ${leg * 1000} mm, extent ${extent * 1000} mm, no gap');
          }
        }
        if (checked == 0) throw "Tracked CAD welding did not produce a bead";
        if (tipSamples == 0 || maxTipError >= 0.0001)
          throw 'Tracked CAD tip error ${maxTipError * 1000} mm exceeds 0.1 mm ($tipSamples samples)';
        println('Tracked CAD tip: maximum transverse error ${maxTipError * 1000} mm over $tipSamples plant samples');
        if (wholeMission) {
          for (index in 0...authored.steps.length) {
            if (authored.steps[index].kind == "weld" && !completedSteps.exists(index))
              throw 'Tracked CAD mission omitted the bead for weld step $index';
          }
        }
        if (host.latestObservation(id, "map", Transform3.identity()) != null)
          throw "Completed CAD welding retained optical acquisition after releasing its motion owner";
        println('Application tracked CAD welding: ${wholeMission ? "whole mission" : "first seam"} complete at ${Present.of(simulation.activeSession()).simulationTime()} s, $checked beads, ${mission.weldRestarts()} restarts');
      }
    }
    if (!simulation.reset()) throw "Application laser session could not reset";
    final resetStream = host.acquire(id);
    final reset = receive();
    resetStream.dispose();
    if (reset.profile.sequence != 1 || reset.profile.captureTime >= later.profile.captureTime)
      throw "Application reset did not begin a new laser source epoch";
    println('Application rendered laser source: $seen points, delayed advancing captures and reset epoch passed');
  }
}
