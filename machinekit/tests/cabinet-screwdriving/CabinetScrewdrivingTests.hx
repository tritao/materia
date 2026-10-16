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
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningRetentionEvidence;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import machinekit.assembly.AssemblyFasteningCapture;

/** Actual shared-runner operation on the cabinet's named controller joint.
 * Reference modeled tightening and opt-in full physical tightening share the
 * actual tool sequence. Evidence retains its source and qualification scope.
 */
class CabinetScrewdrivingTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  public static function main():Void {
    var args=Sys.args();run(args.length==0 ? "build/evaluation.json" : args[0],false,8,0.002,"auto",8,false);
  }
  public static function run(path:String,fullPhysical:Bool,noSlipIterations:Int=8,timestepSeconds:Float=0.002,jacobianMode:String="auto",physicsSubsteps:Int=8,writeArtifacts:Bool=false):Void {
    if (physicsSubsteps<1 || physicsSubsteps>256) throw "Physics substep floor must be 1..256";
    if (["auto","dense","sparse"].indexOf(jacobianMode)<0) throw "Jacobian comparison mode must be auto, dense or sparse";
    if (!Math.isFinite(timestepSeconds) || timestepSeconds<=0 || timestepSeconds>0.01) throw "Physical comparison timestep must be positive and at most 10 ms";
    if (noSlipIterations<0 || noSlipIterations>64) throw "NoSlip comparison iterations must be between zero and 64";
    if (writeArtifacts) if (FileSystem.exists(path)) FileSystem.deleteFile(path);
    if (writeArtifacts) FileSystem.createDirectory(path+".artifacts");
    if (writeArtifacts) if (FileSystem.exists(path+".artifacts/failure.json")) FileSystem.deleteFile(path+".artifacts/failure.json");
    AssemblyStagingChecks.run();
    CabinetScrewToolChecks.run();
    var scene=CabinetScrewdrivingCell.scene(fullPhysical),bytes=SceneArtifact.encode(scene);
    var hash=app.PreparedProjectCache.hex(haxe.crypto.Sha256.make(bytes));
    if (writeArtifacts) File.saveBytes(path+".artifacts/scene.mtrg",bytes);
    var definition=scene.missions[0];
    var assembly=scene.assemblyDefinition;
    if (assembly == null) throw "Controller screw cell lost its assembly";
    check([for (part in assembly.occurrences) if (part.id == "work/controller-screw2") part].length == (fullPhysical ? 0 : 1),
      "The process reference must include both actual screws; the legacy physical scene remains single-screw");
    var job=materia.project.SceneScrewInvocation.job(definition.steps[0].screw,definition.steps);
    if (job == null) throw "Controller screw sequence lost its CAD job";
    var jobs=[for (step in definition.steps) materia.project.SceneScrewInvocation.job(step.screw,definition.steps)];
    check(job.screw == "work/controller-screw1" && job.frame == "work/controller-support1" && job.clamped == "work/controller",
      "Controller screw sequence must retain the exact three occurrence identities");
    var decoded=SceneArtifact.decode(bytes);
    var decodedJob=materia.project.SceneScrewInvocation.job(decoded.missions[0].steps[0].screw,decoded.missions[0].steps);
    check(decodedJob != null && decodedJob.program.targetTorque==(fullPhysical ? 0.012 : 2.15) &&
      decodedJob.program.targetTorqueSource==(fullPhysical ? "simulation-reference:cabinet-controller/M3/physical" : "simulation-reference:cabinet-controller/M3"),
      "Scene round-trip must preserve the explicit simulation target and its source");
    if (!fullPhysical) {
    var processEngagement=decoded.missions[0].screwEngagement;
    check(processEngagement!=null && processEngagement.mode==materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.ProcessModel,
      "Cabinet reference must explicitly select shared process-model fastening");
    var referenceAngle=(job.program.targetTorque-job.simulation.prevailingTorque)/job.simulation.stiffnessNmPerRad;
    check(referenceAngle >= job.program.minimumAngle && referenceAngle <= job.program.maximumAngle &&
      job.simulation.stripTorque > job.program.targetTorque,
      "Reference joint response must reach its demonstration target inside its angle window before stripping");
    } else {
      var decodedEngagement=decoded.missions[0].screwEngagement;
      check(decodedJob!=null && decodedJob.physicalTightening!=null && decodedEngagement!=null &&
      decodedEngagement.mode==materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalTightening,
      "Saved scene must preserve the explicit full physical mode and joint qualification");
      var savedProject=decoded.project;
      if (savedProject==null || savedProject.simulation==null) throw "Saved physical cell lost its numerical profile";
      var savedProfile=savedProject.simulation;
      check(savedProfile.backend=="mujoco" && savedProfile.timestepSeconds==0.002 && savedProfile.physicsSubsteps==8 &&
        savedProfile.noSlipIterations==8 && savedProfile.noSlipTolerance==1e-12 &&
        savedProfile.solverMemoryBytes=="134217728" && savedProfile.contactWindows==true,
        "Saved physical cell must preserve its explicit reference physics; trial overrides remain separate");
    }
    if (writeArtifacts) File.saveContent(path+".artifacts/job.json",Json.stringify(job,null,"\t")+"\n");
    var generated=new ProjectArtifactLoader().load(bytes);
    if (fullPhysical) {
      for (id in [job.screw,job.clamped]) {
        var objects=[for (object in generated.objects) if (object.id=="project:"+id) object];
        check(objects.length==1 && objects[0].dynamicBody,"Saved physical scene must declare its independently simulated parts");
        check([for (joint in assembly.joints) if (joint.parent==id || joint.child==id) joint].length==0,
          "A staged dynamic part must not retain a finished-design joint");
      }
    } else for (object in generated.objects) for (planned in jobs)
      if (planned!=null && object.id=="project:"+planned.screw) object.dynamicBody=true;
    var manifest=FileSystem.fullPath("../../examples/cabinet-assembly/"+(fullPhysical ? "physical-fastening.project.json" : "fastening.project.json"));
    var session=new ProjectDocumentSession(null,false);
    var simulation=new ApplicationSimulation(new RobotWorld(),ApplicationSimulation.MUJOCO,fullPhysical ?
      {physicsSubsteps:physicsSubsteps,jacobian:switch jacobianMode {case "dense":NativeKitSimConstants.NKSIM_JACOBIAN_DENSE;
        case "sparse":NativeKitSimConstants.NKSIM_JACOBIAN_SPARSE;default:NativeKitSimConstants.NKSIM_JACOBIAN_AUTO;},
        noSlipIterations:noSlipIterations,noSlipTolerance:1e-12,solverMemoryBytes:haxe.Int64.ofInt(128*1024*1024),contactWindows:true} : null);
    if (fullPhysical) simulation.setTimestep(timestepSeconds);
    var trace:Array<Dynamic> = [];
    var driveEvidence:Null<FasteningEvidence> = null;
    var retentionEvidence:Null<FasteningRetentionEvidence> = null;
    var startBinding:Null<processkit.screwdriving.ScrewStartBinding.ScrewStartObservation> = null;
    var resolvedPolicy:Null<robotkit.manipulation.FasteningPolicy> = null;
    // Explicit simulation-reference withdrawal qualification, independent of
    // incoming data. Product/supplier installation policies remain unset.
    var withdrawalToolId="arm/tool/driver/carrier.screwdriver",minimumWithdrawalClearanceM=0.019;
    var terminalAcquisition:Null<FasteningAcquisition> = null;
    var terminalDriveStopAcknowledged:Null<Bool> = null;
    var terminalMissionFailure:Null<String> = null;
    var rejectingDrive:Null<FasteningAcquisition> = null;
    var rejectingWithdrawal:Null<FasteningRetentionAcquisition> = null;
    var referenceRun:Null<AssemblyRun> = null;
    var referenceCapture:Null<AssemblyFasteningCapture> = null;
    var wallStarted=Sys.time();
    var maximumBoundedServoRows=0;
    var lastActuatorStats:Dynamic=null;
    var physics=fullPhysical ? {timestepSeconds:timestepSeconds,physicsSubstepFloor:physicsSubsteps,jacobian:jacobianMode,noSlipIterations:noSlipIterations,noSlipTolerance:1e-12,solverMemoryBytes:128*1024*1024,contactWindows:true} : null;
    try {
      session.openGeneratedProject(generated,manifest);
      check(simulation.rebuild(session.sensors,session.scene,session),'Controller screw cell: ${simulation.error}');
      var mission=simulation.missionPlayer(),clock=simulation.activeSession();
      if (mission == null || clock == null) throw "Controller screw cell lost its active mission";
      if (fullPhysical) {
        var reference=new AssemblyRecipe({version:AssemblyRecipe.VERSION,product:"simulation-reference:controller-first-screw",
          lengthUnit:"mm",parts:[job.screw],tools:[withdrawalToolId],connections:[],operations:[{
            id:"install-reference-screw",label:"Reference controller screw",skill:"screwdrive",executor:"robot",requires:[],
            parts:[job.screw],tools:[withdrawalToolId],recovery:"Stop and inspect the reference joint",checks:[{
              id:"installed",kind:"fastener",subject:job.screw,fasteningScope:"installed",fasteningTorqueSource:Actuator,
              fasteningPolicy:processkit.screwdriving.ScrewScenePlan.physicalPolicy(job).configuration(),
              fasteningLeadInM:job.simulation.leadInMm/1000,
              fasteningRetention:{toolId:withdrawalToolId,minimumClearanceM:minimumWithdrawalClearanceM}}]}]});
        referenceRun=new AssemblyRun(reference,"simulation");
        referenceCapture=mission.captureAssemblyFastening(referenceRun,"install-reference-screw","installed",0);
        var clamped=mission.assemblyParts.get("project:"+job.clamped),threadedMember=mission.assemblyParts.get("project:"+job.frame);
        var sameBody=clamped.nativeBody()==threadedMember.threadedBody();
        if (writeArtifacts) File.saveContent(path+".artifacts/native-roles.json",Json.stringify({clamped:job.clamped,threaded:job.frame,
          headSeatSharesThreadBody:sameBody},null,"\t")+"\n");
        check(!sameBody,"Full physical clamp needs an independently simulated clamped member, outside the thread anchor's rigid body");
      }
      var nextWallReport=Sys.time()+10;
      var phases:Map<String,Bool> = [],picked=false,threaded=false,lastPhase="",nextTrace=0.0;
      var pickedIds:Map<String,Bool> = [];
      var original=simulation.environmentObject("project:"+job.screw);
      if (original == null) throw "Controller screw cell lost its free screw";
      function observePhysical(driver:processkit.simulation.SimulatedScrewdriver):Void {
        if (!fullPhysical) return;
        var binding=driver.physicalStart();
        if (binding==null) {
          if (driveEvidence!=null) throw "Started physical drive lost its measured-start binding";
          return;
        }
        var sample=driver.physicalWithdrawalAcquisition();
        if (sample==null) throw "Physical drive/withdrawal lost its matched owner acquisition";
        terminalAcquisition=FasteningEvidence.copy(sample.acquisition);
        terminalDriveStopAcknowledged=driver.physicalStopAcknowledged(job.screw);
        if (driveEvidence==null) {
          startBinding=binding;
          var nominal=processkit.screwdriving.ScrewScenePlan.physicalPolicy(job);
          var bound=processkit.screwdriving.ScrewStartBinding.policy(nominal,job.simulation.leadInMm/1000,binding,sample.acquisition);
          resolvedPolicy=bound;
          driveEvidence=new FasteningEvidence(bound,job.screw,Actuator,"simulation");
        }
        var drive=driveEvidence;
        if (drive==null) throw "Physical drive gate unavailable";
        if (drive.phase==Failed) return;
        if (drive.phase!=Complete) {
          if (drive.observe(sample.acquisition)==Failed) {
            rejectingDrive=FasteningEvidence.copy(sample.acquisition);
            // Acceptance is passive. Let the existing owner finish its bounded
            // stop; preserve the rejecting frame independently of later braking.
            return;
          }
          if (drive.phase==Complete) retentionEvidence=new FasteningRetentionEvidence(drive,withdrawalToolId,minimumWithdrawalClearanceM);
        } else {
          var retention=retentionEvidence;
          if (retention==null) throw "Accepted drive lost its continuous withdrawal gate";
          if (retention.phase!=Complete && retention.observe(sample)==Failed) {
            if (rejectingWithdrawal==null) rejectingWithdrawal=FasteningRetentionEvidence.copy(sample);
          }
        }
      }
      while (!mission.finished && mission.failure == null && clock.simulationTime() < 180) {
        simulation.step();
        if (Sys.time()>=nextWallReport) {
          var frame=clock.capture();
          var interval=fullPhysical ? frame.contactWindowOn(clock.objectBody(original),mission.assemblyParts.get("project:"+job.clamped).nativeBody()) : null;
          Sys.println('Controller screw progress: ${clock.simulationTime()} simulated seconds in ${Sys.time()-wallStarted} wall seconds, ${frame.contactCount()} contacts, ${interval==null ? "unavailable" : Std.string(interval.substepCount)} measured substeps');
          frame.dispose();Sys.stdout().flush();nextWallReport=Sys.time()+10;
        }
        var runner=@:privateAccess mission.screwing;
        var phase=runner == null ? "Preparing" : Std.string(@:privateAccess runner.phase);
        phases.set(phase,true);
        var tools=@:privateAccess simulation.tools;
        if (fullPhysical && driveEvidence!=null && (tools==null || tools.screwdrivers.length!=1))
          throw "Started physical drive lost its shared tool owner";
        if (tools != null && tools.screwdrivers.length == 1) {
          var driver=tools.screwdrivers[0];
          if (fullPhysical) {
            var stats=new NativeKitSimMujoco.nksim_mujoco_actuator_stats();
            stats.set_struct_size(NativeKitSimMujoco.nksim_mujoco_actuator_stats.size());
            var frame=clock.capture();
            var status=NativeKitSimMujoco.nksim_mujoco_frame_get_actuator_stats(frame.nativeHandle(),stats);
            frame.dispose();
            nativekit.sim.SimWorld.check(status.status,"cabinet.actuatorStats");
            var rows=stats.get_bounded_servo_rows();
            if (rows>maximumBoundedServoRows) {
              maximumBoundedServoRows=rows;
              Sys.println('Controller screw bounded servos active: $rows rows at ${clock.simulationTime()} seconds');
              Sys.stdout().flush();
            }
            lastActuatorStats={actuatorCount:stats.get_actuator_count(),boundedServoRows:rows,
              boundedServoCompiled:stats.get_bounded_servo_compiled()==1,maximumBoundedServoRows:maximumBoundedServoRows};
          }
          if (driver.carried() == original) picked=true;
          for (planned in jobs) if (planned!=null && driver.carried()==simulation.environmentObject("project:"+planned.screw))
            pickedIds.set(planned.screw,true);
          if (driver.physicalThreadAttached()) threaded=true;
          observePhysical(driver);
          if (phase != lastPhase || clock.simulationTime() >= nextTrace) {
            var reading=driver.reading(),pose=simulation.simulation.objectPose(original);
            var intervalEvidence:Dynamic=null;
            if (fullPhysical) {
              var captured=clock.capture();
              var interval=captured.contactWindowOn(clock.objectBody(original),mission.assemblyParts.get("project:"+job.clamped).nativeBody());
              if (interval!=null) {
                var mean=interval.meanWrenchOn(clock.objectBody(original));
                intervalEvidence={startTimeSeconds:interval.startTimeSeconds,endTimeSeconds:interval.endTimeSeconds,
                  substepCount:interval.substepCount,peakPairLoadN:interval.peakPairLoadN,meanForceOnScrewN:[mean.forceX,mean.forceY,mean.forceZ]};
              }
              captured.dispose();
            }
            trace.push({timeSeconds:clock.simulationTime(),phase:phase,reading:reading,pose:pose,
              runnerFailure:runner==null ? null : runner.failure(),
              physical:fullPhysical ? driver.physicalObservation() : null,
              ownerDriveStopAcknowledged:fullPhysical ? driver.physicalStopAcknowledged(job.screw) : null,failure:fullPhysical ? driver.physicalFailure() : null,
              rejectingAcquisition:fullPhysical ? driver.physicalFailureAcquisition() : null,
              withdrawal:fullPhysical ? driver.physicalWithdrawalAcquisition() : null,
              clampedPose:fullPhysical ? mission.assemblyParts.get("project:"+job.clamped).pose() : null,contactInterval:intervalEvidence,
              seatOffsetM:fullPhysical ? seatOffset(mission,job) : null,actuatorStats:lastActuatorStats});
            Sys.println('Controller screw $phase at ${clock.simulationTime()} s: ${Json.stringify(reading)}');
            Sys.stdout().flush();nextTrace=clock.simulationTime()+5;
          }
        }
        lastPhase=phase;
      }
      terminalMissionFailure=mission.failure;
      if (driveEvidence!=null) check(driveEvidence.phase!=Failed,'Live cabinet drive evidence refused: ${driveEvidence.failure}');
      if (retentionEvidence!=null) check(retentionEvidence.phase!=Failed,'Live cabinet withdrawal refused: ${retentionEvidence.failure}');
      check(mission.finished && mission.failure == null && mission.completed == jobs.length,
        'Controller screw refused: ${mission.failure}, phase $lastPhase at ${clock.simulationTime()} s');
      check(picked,"Controller screw must be picked from its identified presenter");
      check(fullPhysical ? threaded : !threaded,"Only the optional physical scene may retain a physical thread during tightening");
      for (phase in ["PickupApproach","PickupContact","Sealing","PickupRetract","WorkApproach","Engage","Driving","Stopping","Releasing","Retracting"])
        check(phases.exists(phase),'Controller screw skipped observed phase $phase');
      check(mission.screwResults.length == jobs.length,"Each controller screw needs its own shared-runner result");
      var result=mission.screwResults[0];
      check(result.fastening == job.fastening && result.outcome == ScrewdriverContract.OK &&
        (fullPhysical || Math.abs(result.torqueNm-job.program.targetTorque) < 1e-8),"Reference process result must match its named qualified program");
      var fixture=mission.assemblyParts.get("project:"+job.frame);
      var acquired:Array<FasteningAcquisition> = [];
      var withdrawn:Array<FasteningRetentionAcquisition> = [];
      if (!fullPhysical) for (planned in jobs) {
        if (planned==null) throw "Controller process lost a screw job";
        var installed=simulation.environmentObject("project:"+planned.screw);
        var results=[for (value in mission.screwResults) if (value.fastening==planned.fastening) value];
        check(pickedIds.exists(planned.screw),"Each actual screw must be picked from its own presenter");
        check(results.length==1 && results[0].outcome==ScrewdriverContract.OK &&
          Math.abs(results[0].torqueNm-planned.program.targetTorque)<1e-8,"Each screw needs its own successful modeled result");
        check(mission.assemblyParts.get("project:"+planned.frame).carries(installed),"Each named support must retain its identified screw");
        var error=seatOffset(mission,planned);
        check(Math.sqrt(error.x*error.x+error.y*error.y)<=planned.simulation.leadInMm/1000 && Math.abs(error.z)<0.00015,
          "Both screws must remain at their independently named seats");
      }
      else {
        var tools=@:privateAccess simulation.tools;
        if (tools==null || tools.screwdrivers.length!=1) throw "Physical reference lost its shared driver";
        var driver=tools.screwdrivers[0];
        check(driver.model==null && !fixture.carries(original) && driver.carried()==null,
          "Physical tightening must release the socket without a process model or fixture hold");
        var drive=driveEvidence,retention=retentionEvidence,policy=resolvedPolicy;
        if (drive==null || retention==null || policy==null || startBinding==null)
          throw "Actual cabinet screw has no continuous measured-start/drive/withdrawal evidence";
        acquired=drive.snapshot();
        var replay=FasteningEvidence.replay(policy,job.screw,Actuator,"simulation",acquired);
        check(Json.stringify(acquired)==Json.stringify(driver.physicalEvidence(job.screw)),
          "Live cabinet drive capture must match the owner's complete acquisition stream");
        // Continue the same stream after mission completion if the independently
        // measured clearance still needs its fresh stable interval. The shared
        // gate retains the original drive deadline and all acceptance limits.
        while (retention.phase!=Complete && retention.phase!=Failed) {simulation.step();observePhysical(driver);}
        check(retention.phase==Complete,'Live cabinet withdrawal refused: ${retention.failure}');
        withdrawn=retention.snapshot();
        var captured=referenceCapture,run=referenceRun;
        if (captured==null || run==null) throw "Physical operation lost its recipe-bound mission capture";
        check(captured.phase==Complete && Json.stringify(captured.driveAcquisitions())==Json.stringify(acquired) &&
          Json.stringify(captured.withdrawalAcquisitions())==Json.stringify(withdrawn),
          "Production mission capture must preserve every drive/withdrawal frame seen by the independent test observer");
        captured.complete();
        check(run.finished(),"Accepted physical reference must complete its own one-joint recipe");
        check(FasteningRetentionEvidence.replay(replay,withdrawalToolId,minimumWithdrawalClearanceM,withdrawn).phase==Complete,
          "Actual cabinet withdrawal must independently replay through the shared retention gate");
      }
      var moduleSeat:Dynamic=null;
      if (fullPhysical) {
        var target=new cadkit.modeling.AssemblyState(assembly,scene.assemblyState).worldPose(job.clamped);
        var actual=mission.assemblyParts.get("project:"+job.clamped).pose();
        var dx=actual.position[0]-target.x*scene.metresPerUnit;
        var dy=actual.position[1]-target.y*scene.metresPerUnit;
        var dz=actual.position[2]-target.z*scene.metresPerUnit;
        var dot=Math.abs(actual.rotation[0]*target.qx+actual.rotation[1]*target.qy+
          actual.rotation[2]*target.qz+actual.rotation[3]*target.qw);
        var positionErrorMm=1000*Math.sqrt(dx*dx+dy*dy+dz*dz),angleErrorRad=2*Math.acos(Math.min(1,dot));
        var checks=[for (c in new CabinetProduct().recipe().operation("place-controller").checks) if (c.kind=="pose") c];
        if (checks.length!=1) throw "Controller reference needs its authored recipe pose check";
        var limit=checks[0],positionLimit=checks[0].positionToleranceMm,angleLimit=checks[0].angleToleranceRad;
        if (positionLimit==null || angleLimit==null) throw "Controller recipe pose bounds are unavailable";
        check(positionErrorMm<=positionLimit && angleErrorRad<=angleLimit,
          'Fastening displaced the module outside its authored placement bounds: $positionErrorMm mm / $angleErrorRad rad');
        moduleSeat={positionErrorMm:positionErrorMm,angleErrorRad:angleErrorRad,reference:"staged CAD target",
          positionToleranceMm:limit.positionToleranceMm,angleToleranceRad:limit.angleToleranceRad};
      }
      var offset=seatOffset(mission,job);
      check(Math.sqrt(offset.x*offset.x+offset.y*offset.y) <= job.simulation.leadInMm/1000 && Math.abs(offset.z) < 0.00015,
        'Controller screw did not remain on its named CAD seat: ${Json.stringify(offset)}');
      check(simulation.heldObjectIds().length == 0,"Controller screw must leave the bit after release");
      if (writeArtifacts) File.saveContent(path,Json.stringify({version:3,backend:fullPhysical ? "MuJoCo" : "deterministic",sceneSha256:hash,
        scope:fullPhysical ? "shared screwdriver physical reference operation" : "shared screwdriver reference operation",startingSetup:[fullPhysical ? "controller initially seated as an independent dynamic part" : "controller already seated","supports initially fitted"],
        exclusions:["support installation","vacuum seal performance",fullPhysical ? "supplier joint qualification" : "retained clamp qualification","cabinet recipe completion","hardware qualification"],
        torqueProvenance:fullPhysical ? "actuator" : "joint process model after geometric engagement",clampMeasurementAvailable:fullPhysical,
        fasteningAcquisitions:acquired,fasteningRetentionAcquisitions:withdrawn,fullPhysical:fullPhysical,
        fasteningRetention:fullPhysical ? {toolId:withdrawalToolId,minimumClearanceM:minimumWithdrawalClearanceM} : null,
        program:job.program,physicalProfile:job.physicalTightening,
        nominalFasteningPolicy:fullPhysical ? processkit.screwdriving.ScrewScenePlan.physicalPolicy(job) : null,
        fasteningPolicy:resolvedPolicy,startBinding:startBinding,moduleSeat:moduleSeat,
        referenceAssemblyRecipe:referenceRun==null ? null : haxe.Json.parse(referenceRun.recipe.encode()),
        referenceAssemblyRun:referenceRun==null ? null : haxe.Json.parse(referenceRun.report()),
        physics:physics,actuatorStats:lastActuatorStats,terminalDriveStopAcknowledged:terminalDriveStopAcknowledged,
        targetTorqueNm:job.program.targetTorque,targetTorqueSource:job.program.targetTorqueSource,
        job:job.fastening,screw:job.screw,picked:picked,physicalThreadObserved:threaded,result:result,seatOffsetM:offset,
        timeSeconds:clock.simulationTime(),wallSeconds:Sys.time()-wallStarted,trace:trace},null,"\t")+"\n");
      simulation.clear();session.dispose();
    } catch (error:Dynamic) {
      if (writeArtifacts) File.saveContent(path+".artifacts/failure.json",Json.stringify({sceneSha256:hash,fullPhysical:fullPhysical,physics:physics,actuatorStats:lastActuatorStats,job:job,
        wallSeconds:Sys.time()-wallStarted,error:Std.string(error),missionFailure:terminalMissionFailure,trace:trace,
        fasteningAcquisitions:driveEvidence==null ? [] : driveEvidence.snapshot(),
        fasteningRetentionAcquisitions:retentionEvidence==null ? [] : retentionEvidence.snapshot(),
        fasteningPolicy:resolvedPolicy,startBinding:startBinding,
        referenceAssemblyRecipe:referenceRun==null ? null : haxe.Json.parse(referenceRun.recipe.encode()),
        referenceAssemblyRun:referenceRun==null ? null : haxe.Json.parse(referenceRun.report()),
        referenceCapture:referenceCapture==null ? null : {phase:Std.string(referenceCapture.phase),failure:referenceCapture.failure,
          fasteningAcquisitions:referenceCapture.driveAcquisitions(),fasteningRetentionAcquisitions:referenceCapture.withdrawalAcquisitions(),
          rejectingDrive:referenceCapture.rejectedDriveAcquisition(),rejectingWithdrawal:referenceCapture.rejectedWithdrawalAcquisition()},
        fasteningRetention:fullPhysical ? {toolId:withdrawalToolId,minimumClearanceM:minimumWithdrawalClearanceM} : null,
        terminalAcquisition:terminalAcquisition,terminalDriveStopAcknowledged:terminalDriveStopAcknowledged,rejectingDrive:rejectingDrive,rejectingWithdrawal:rejectingWithdrawal},null,"\t")+"\n");
      simulation.clear();session.dispose();throw error;
    }
    Sys.println(fullPhysical ? "Controller screw: full physical tightening, zero drive, socket release and post-withdrawal clamp passed." :
      "Controller screw: shared runner pickup, geometric engagement, model tightening, release and retained seat passed.");
  }
  static function seatOffset(mission:app.MissionPlayer,job:materia.project.SceneScrewDefinition.SceneScrew):materia.assembly.AssemblyRecord.AssemblyFrame {
    var actual=mission.assemblyParts.get("project:"+job.screw).pose(),live=mission.assemblyParts.get("project:"+job.frame).pose();
    var socket=AssemblyFrames.compose({x:actual.position[0],y:actual.position[1],z:actual.position[2],
      qx:actual.rotation[0],qy:actual.rotation[1],qz:actual.rotation[2],qw:actual.rotation[3]},job.socket);
    var seat=AssemblyFrames.compose({x:live.position[0],y:live.position[1],z:live.position[2],
      qx:live.rotation[0],qy:live.rotation[1],qz:live.rotation[2],qw:live.rotation[3]},job.seat);
    return AssemblyFrames.compose(AssemblyFrames.inverse(seat),socket);
  }

}
