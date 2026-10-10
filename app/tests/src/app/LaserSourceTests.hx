package app;

import haxeon.platform.NativeKitRuntime;
import nativekit.ffi.NativeKitTypes;
import haxeon.gpu.Surface;
import nativekit.scene.SceneRenderer;
import robotkit.world.RobotWorld;
import robotkit.spatial.Transform3;
import processkit.perception.LaserSeamTracker.LaserProfileCapture;

/** Real-GPU sensor lifecycle and optional first-seam execution against the CAD cell. */
@:access(MissionPlayer)
@:access(processkit.TrackedWeldingRunner)
@:access(processkit.perception.LaserSeamTracker)
class LaserSourceTests {
  /** Preserve the actual rejected capture, rather than replaying synthetic
   * nominal profiles to diagnose a six-axis optical correspondence failure. */
  static function recordFailure(root:String,mission:MissionPlayer):Void {
    try {
      var tracked=mission.trackedWelding;
      if(tracked==null)return;
      var capture=tracked.tracking.tracker.latest,problem=tracked.problem;
      if(capture==null || problem==null)return;
      function vector(value:robotkit.spatial.Vec3):Array<Float> return [value.x,value.y,value.z];
      var camera=capture.captureToWork,rotation=camera.rotation,c=capture.calibration;
      var data={failure:mission.failure,distance:tracked.distance,runIndex:tracked.runIndex,runCount:tracked.runCount,
        frame:capture.workFrame,sequence:capture.profile.sequence,captureTime:capture.profile.captureTime,
        deliveryTime:capture.profile.deliveryTime,clock:capture.profile.clock,
        cameraPosition:vector(camera.translation),cameraRotation:[rotation.x,rotation.y,rotation.z,rotation.w],
        calibration:{normal:[c.normal.x,c.normal.y,c.normal.z],axis:[c.axis.x,c.axis.y,c.axis.z],offset:c.offsetMeters},
        points:[for(point in capture.profile.points)[point.x,point.y,point.z]],
        segments:[for(segment in problem.plan.segments) {
          var prior:processkit.WeldJointGeometry=cast segment.joint;
          {name:segment.name,start:vector(prior.start),stop:vector(prior.stop),faceA:vector(prior.faceA),faceB:vector(prior.faceB)};
        }]};
      var path=root+"/app/build/p5-cad-laser-failure.json";
      sys.io.File.saveContent(path,haxe.Json.stringify(data));
      Sys.println('Rejected CAD laser capture recorded: $path');
    }catch(error:Dynamic)Sys.println('Could not record rejected CAD laser capture: ${Std.string(error)}');
  }

  public static function run(root:String):Void {
    var runtime=NativeKitRuntime.start();
    var options=new WindowOptions();
    options.set_width(64);options.set_height(64);options.set_title("Laser source test");
    options.set_owner(WindowHandle.invalid());options.set_kind(WindowKind.Normal);
    var window=runtime.createWindow(options),surface=Surface.create(window,64,64);
    var ready=false;
    var subscription=runtime.events.listen(event -> {switch event {
      case SurfaceReady(value):if(value.rawValue()==surface.nativeHandle().rawValue())ready=true;
      case _:
    }});
    var deadline=Sys.time()+5;
    while(!ready && Sys.time()<deadline)runtime.events.poll();
    if(!ready)throw "Laser source GPU surface did not become ready";
    var gpu=surface.createRenderer();
    var session=new ProjectDocumentSession(null,false);
    var simulation=new ApplicationSimulation(new RobotWorld());
    if(Sys.getEnv("LASER_WELD_BACKEND")=="mujoco")simulation.setBackend(ApplicationSimulation.MUJOCO);
    simulation.laserRendererFactory=() -> SceneRenderer.create(gpu.nativeHandle());
    try {
      var diagnosticProject=Sys.getEnv("LASER_WELD_PROJECT");
      var manifest=sys.FileSystem.fullPath(diagnosticProject==null ?
        root+"/machinekit/examples/robot-welder/materia.tracking.project.json" : diagnosticProject);
      var generated=MateriaProjectRunner.loadProject(manifest);
      session.openGeneratedProject(generated,manifest);
      if(!simulation.rebuild(session.sensors,session.scene,session))throw simulation.error;
      var mission:MissionPlayer=cast simulation.missionPlayer();
      var host:SimulatedLaserProfiles=cast mission.laserProfiles;
      if(host==null)throw "Tracked mobile cell did not attach its rendered source";
      var sensors=[for(sensor in session.robotSensors)if(sensor.kind=="laser")sensor];
      if(sensors.length!=1)throw "Tracked cell did not export one laser source";
      var id=sensors[0].id;
      function receive():LaserProfileCapture {
        var end=simulation.activeSession().simulationTime()+30;
        while(simulation.activeSession().simulationTime()<end) {
          simulation.step();
          if(host.failure!=null)throw 'Application laser capture failed: ${host.failure}';
          if(mission.failure!=null)throw mission.failure;
          var observation=host.latestObservation(id,"map",Transform3.identity());
          if(observation!=null)return cast observation;
        }
        throw "Application rendered source never delivered an observation";
      }
      if(host.latestObservation(id,"map",Transform3.identity())!=null)
        throw "An unstepped laser source already has a delivered observation";
      var first=receive();
      if(first.profile.sequence<1 || first.profile.clock=="unspecified" ||
          first.profile.deliveryTime-first.profile.captureTime<0.019999)
        throw "Application laser observation lost its source stamps or latency";
      var sequence=first.profile.sequence;
      for(_ in 0...10)simulation.step();
      var later=host.observation(id,"map",Transform3.identity());
      if(later.profile.sequence<=sequence || later.profile.captureTime<=first.profile.captureTime)
        throw "Application laser observations did not advance with simulation time";
      if(Sys.getEnv("PROJECT_SOURCE_ONLY")=="laser-weld") {
        var authored:materia.project.SceneArtifact.SceneArtifactMission=cast generated.mission;
        var firstWeld=-1;
        for(index in 0...authored.steps.length)if(firstWeld<0 && authored.steps[index].kind=="weld")firstWeld=index;
        if(firstWeld<0)throw "Tracked CAD mission has no weld";
        var limit=simulation.activeSession().simulationTime()+1500;
        var lastPhase="";
        while((diagnosticProject==null ? mission.stepIndex<=firstWeld : !mission.finished) &&
            !mission.finished && simulation.activeSession().simulationTime()<limit) {
          simulation.step();
          if(host.failure!=null)throw host.failure;
          if(mission.failure!=null) {
            recordFailure(root,mission);
            throw 'Tracked CAD welding failed at ${simulation.activeSession().simulationTime()} s: ${mission.failure}';
          }
          var report=mission.planReport();
          if(report!=lastPhase && mission.weldingStep()>=0) {Sys.println(report);lastPhase=report;}
        }
        if(mission.stepIndex<=firstWeld)throw "Tracked CAD welding did not complete its first seam";
        if(diagnosticProject!=null && !mission.finished)throw "Tracked CAD diagnostic did not complete its checked stow";
        var beads:WeldBeads=cast simulation.weldBeads();
        var checked=0;
        for(entry in beads.beads)if(entry.step==firstWeld) {
          checked++;
          var leg=entry.bead.meanLeg(0.3,0.7),extent=entry.bead.extent();
          if(Math.abs(leg-entry.weld.legSize)>0.0005 || Math.abs(extent-entry.bead.length)>0.002 || entry.bead.gaps()>0)
            throw 'Tracked CAD bead failed: leg ${leg*1000} mm, extent ${extent*1000} mm, gaps ${entry.bead.gaps()}';
          Sys.println('Tracked CAD bead: leg ${leg*1000} mm, extent ${extent*1000} mm, no gap');
        }
        if(checked==0)throw "Tracked CAD welding did not produce a bead";
        Sys.println('Application tracked CAD welding: first seam complete at ${simulation.activeSession().simulationTime()} s, ${mission.weldRestarts()} restarts');
      }
      if(!simulation.reset())throw "Application laser session could not reset";
      var reset=receive();
      if(reset.profile.sequence!=1 || reset.profile.captureTime>=later.profile.captureTime)
        throw "Application reset did not begin a new laser source epoch";
      Sys.println('Application rendered laser source: ${first.profile.points.length} points, delayed advancing captures and reset epoch passed');
    } catch(error:Dynamic) {
      simulation.dispose();session.dispose();subscription.dispose();gpu.dispose();surface.dispose();runtime.dispose();throw error;
    }
    simulation.dispose();session.dispose();subscription.dispose();gpu.dispose();surface.dispose();runtime.dispose();
  }
}
