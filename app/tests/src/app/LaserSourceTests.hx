package app;

import haxeon.platform.NativeKitRuntime;
import nativekit.ffi.NativeKitTypes;
import haxeon.gpu.Surface;
import nativekit.scene.SceneRenderer;
import robotkit.world.RobotWorld;
import robotkit.spatial.Transform3;
import processkit.perception.LaserSeamTracker.LaserProfileCapture;

/** Focused real-GPU application sensor lifecycle check; welding execution is a separate gate. */
class LaserSourceTests {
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
    simulation.laserRendererFactory=() -> SceneRenderer.create(gpu.nativeHandle());
    try {
      var manifest=sys.FileSystem.fullPath(root+"/machinekit/examples/robot-welder/materia.tracking.project.json");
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
          var observation:Null<LaserProfileCapture> = null;
          try observation=host.observation(id,"map",Transform3.identity()) catch(_:Dynamic) {}
          if(observation!=null)return cast observation;
        }
        throw "Application rendered source never delivered an observation";
      }
      var first=receive();
      if(first.profile.sequence<1 || first.profile.clock=="unspecified" ||
          first.profile.deliveryTime-first.profile.captureTime<0.019999)
        throw "Application laser observation lost its source stamps or latency";
      var sequence=first.profile.sequence;
      for(_ in 0...10)simulation.step();
      var later=host.observation(id,"map",Transform3.identity());
      if(later.profile.sequence<=sequence || later.profile.captureTime<=first.profile.captureTime)
        throw "Application laser observations did not advance with simulation time";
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
