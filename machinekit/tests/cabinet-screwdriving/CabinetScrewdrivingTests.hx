import app.ApplicationSimulation;
import app.ProjectArtifactLoader;
import app.ProjectDocumentSession;
import robotkit.world.RobotWorld;
import robotkit.tool.ScrewdriverContract;
import materia.project.SceneArtifact;
import materia.assembly.AssemblyFrames;
import sys.io.File;
import sys.FileSystem;
import haxe.Json;

/** Actual shared-runner operation on the cabinet's named controller joint.
 * Process-model torque is recorded as such; no retained-clamp evidence is invented.
 */
class CabinetScrewdrivingTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  public static function main():Void {
    var args=Sys.args(),path=args.length == 0 ? "build/evaluation.json" : args[0];
    if (FileSystem.exists(path)) FileSystem.deleteFile(path);
    FileSystem.createDirectory(path+".artifacts");
    if (FileSystem.exists(path+".artifacts/failure.json")) FileSystem.deleteFile(path+".artifacts/failure.json");
    AssemblyStagingChecks.run();
    CabinetScrewToolChecks.run();
    var scene=CabinetScrewdrivingCell.scene(),bytes=SceneArtifact.encode(scene);
    var hash=app.PreparedProjectCache.hex(haxe.crypto.Sha256.make(bytes));
    File.saveBytes(path+".artifacts/scene.mtrg",bytes);
    var definition=scene.missions[0];
    var assembly=scene.assemblyDefinition;
    if (assembly == null) throw "Controller screw cell lost its assembly";
    check([for (part in assembly.occurrences) if (part.id == "work/controller-screw2") part].length == 0,
      "The first-screw operation must not preinstall the second screw");
    var job=materia.project.SceneScrewInvocation.job(definition.steps[0].screw,definition.steps);
    if (job == null) throw "Controller screw sequence lost its CAD job";
    check(job.screw == "work/controller-screw1" && job.frame == "work/controller-support1" && job.clamped == "work/controller",
      "Controller screw sequence must retain the exact three occurrence identities");
    var decoded=SceneArtifact.decode(bytes);
    var decodedJob=materia.project.SceneScrewInvocation.job(decoded.missions[0].steps[0].screw,decoded.missions[0].steps);
    check(decodedJob != null && decodedJob.program.targetTorque==2.15 &&
      decodedJob.program.targetTorqueSource=="simulation-reference:cabinet-controller/M3",
      "Scene round-trip must preserve the explicit simulation target and its source");
    var referenceAngle=(job.program.targetTorque-job.simulation.prevailingTorque)/job.simulation.stiffnessNmPerRad;
    check(referenceAngle >= job.program.minimumAngle && referenceAngle <= job.program.maximumAngle &&
      job.simulation.stripTorque > job.program.targetTorque,
      "Reference joint response must reach its demonstration target inside its angle window before stripping");
    var generated=new ProjectArtifactLoader().load(bytes);
    for (object in generated.objects) if (object.id == "project:"+job.screw) object.dynamicBody=true;
    var manifest=FileSystem.fullPath("../../examples/cabinet-assembly/fastening.project.json");
    var session=new ProjectDocumentSession(null,false);
    var simulation=new ApplicationSimulation(new RobotWorld(),ApplicationSimulation.MUJOCO);
    var trace:Array<Dynamic> = [];
    try {
      session.openGeneratedProject(generated,manifest);
      check(simulation.rebuild(session.sensors,session.scene,session),'Controller screw cell: ${simulation.error}');
      var mission=simulation.missionPlayer(),clock=simulation.activeSession();
      if (mission == null || clock == null) throw "Controller screw cell lost its active mission";
      var phases:Map<String,Bool> = [],picked=false,threaded=false,lastPhase="",nextTrace=0.0;
      var original=simulation.environmentObject("project:"+job.screw);
      if (original == null) throw "Controller screw cell lost its free screw";
      while (!mission.finished && mission.failure == null && clock.simulationTime() < 180) {
        simulation.step();
        var runner=@:privateAccess mission.screwing;
        var phase=runner == null ? "Preparing" : Std.string(@:privateAccess runner.phase);
        phases.set(phase,true);
        var tools=@:privateAccess simulation.tools;
        if (tools != null && tools.screwdrivers.length == 1) {
          var driver=tools.screwdrivers[0];
          if (driver.carried() == original) picked=true;
          if (driver.physicalThreadAttached()) threaded=true;
          if (phase != lastPhase || clock.simulationTime() >= nextTrace) {
            var reading=driver.reading(),pose=simulation.simulation.objectPose(original);
            trace.push({timeSeconds:clock.simulationTime(),phase:phase,reading:reading,pose:pose});
            Sys.println('Controller screw $phase at ${clock.simulationTime()} s: ${Json.stringify(reading)}');
            Sys.stdout().flush();nextTrace=clock.simulationTime()+5;
          }
        }
        lastPhase=phase;
      }
      check(mission.finished && mission.failure == null && mission.completed == 1,
        'Controller screw refused: ${mission.failure}, phase $lastPhase at ${clock.simulationTime()} s');
      check(picked && threaded,"Controller screw must be picked from its presenter and driven through the physical thread");
      for (phase in ["PickupApproach","PickupContact","Sealing","PickupRetract","WorkApproach","Engage","Driving","Stopping","Releasing","Retracting"])
        check(phases.exists(phase),'Controller screw skipped observed phase $phase');
      check(mission.screwResults.length == 1,"Controller screw needs exactly one measured runner result");
      var result=mission.screwResults[0];
      check(result.fastening == job.fastening && result.outcome == ScrewdriverContract.OK &&
        Math.abs(result.torqueNm-job.program.targetTorque) < 1e-8,"Reference process result must match its named qualified program");
      var fixture=mission.assemblyParts.get("project:"+job.frame);
      check(fixture.carries(original),"The named support must retain the actual installed screw");
      var actual=mission.assemblyParts.get("project:"+job.screw).pose(),live=fixture.pose();
      var socket=AssemblyFrames.compose({x:actual.position[0],y:actual.position[1],z:actual.position[2],
        qx:actual.rotation[0],qy:actual.rotation[1],qz:actual.rotation[2],qw:actual.rotation[3]},job.socket);
      var seat=AssemblyFrames.compose({x:live.position[0],y:live.position[1],z:live.position[2],
        qx:live.rotation[0],qy:live.rotation[1],qz:live.rotation[2],qw:live.rotation[3]},job.seat);
      var offset=AssemblyFrames.compose(AssemblyFrames.inverse(seat),socket);
      check(Math.sqrt(offset.x*offset.x+offset.y*offset.y) <= job.simulation.leadInMm/1000 && Math.abs(offset.z) < 0.00015,
        'Controller screw did not remain on its named CAD seat: ${Json.stringify(offset)}');
      check(simulation.heldObjectIds().length == 0,"Controller screw must leave the bit after release");
      File.saveContent(path,Json.stringify({version:1,backend:"MuJoCo",sceneSha256:hash,
        scope:"shared screwdriver reference operation",startingSetup:["controller already seated","supports initially fitted"],
        exclusions:["support installation","vacuum seal performance","retained clamp qualification","cabinet recipe completion","hardware qualification"],
        torqueProvenance:"joint process model after physical rundown",clampMeasurementAvailable:false,
        targetTorqueNm:job.program.targetTorque,targetTorqueSource:job.program.targetTorqueSource,
        job:job.fastening,screw:job.screw,picked:picked,physicalThreadObserved:threaded,result:result,seatOffsetM:offset,
        timeSeconds:clock.simulationTime(),trace:trace},null,"\t")+"\n");
      simulation.clear();session.dispose();
    } catch (error:Dynamic) {
      File.saveContent(path+".artifacts/failure.json",Json.stringify({sceneSha256:hash,error:Std.string(error),trace:trace},null,"\t")+"\n");
      simulation.clear();session.dispose();throw error;
    }
    Sys.println("Controller screw: shared runner pickup, physical rundown, model tightening, release and retained seat passed.");
  }
}
