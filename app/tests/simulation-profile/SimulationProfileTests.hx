import app.ApplicationSimulation;
import app.ProjectArtifactLoader;
import app.ProjectDocumentSession;
import app.SimulationProfileSettings;
import materia.project.SceneArtifact;
import materia.project.SceneSimulationProfile.SimulationProfile;
import robotkit.world.RobotWorld;

/** Numerical-profile integration only; no fastening acceptance is claimed. */
class SimulationProfileTests {
  static function check(value:Bool,message:String):Void {if (!value) throw message;}
  static function memory(options:nativekit.sim.SimWorldOptions):String {
    var value=options.solverMemoryBytes;if (value==null) throw "Profile memory missing";
    return haxe.Int64.toStr(value);
  }
  static function measured(simulation:ApplicationSimulation,session:ProjectDocumentSession,dt:Float,substeps:Int,actualSubsteps:Int):Void {
    check(simulation.rebuild(session.sensors,session.scene,session),'Profile world build: ${simulation.error}');
    check(simulation.timestep==dt,"The effective timestep must match the native world's control interval");
    var clock=simulation.activeSession(),mission=simulation.missionPlayer();
    var screw=simulation.environmentObject("project:work/controller-screw1");
    if (clock==null || mission==null || screw==null) throw "Profile fixture lost its live participants";
    simulation.step();
    var frame=clock.capture();
    var window=frame.contactWindowOn(clock.objectBody(screw),mission.assemblyParts.get("project:work/controller-support1").nativeBody());
    Sys.println('Native profile: requested $substeps substeps / $dt s; measured ${window==null ? "unavailable" : Std.string(window.substepCount)+" / "+Std.string(window.durationSeconds)+" s"}');
    check(window!=null && window.substepCount>=substeps && window.substepCount==actualSubsteps && Math.abs(window.endTimeSeconds-window.startTimeSeconds-dt)<1e-12,
      "Saved contact-window enablement, integration floor and timestep must reach the actual native session");
    frame.dispose();
  }
  public static function main():Void {
    var profile:SimulationProfile={backend:"mujoco",timestepSeconds:0.001,physicsSubsteps:8,
      integrator:"implicit-fast",jacobian:"sparse",noSlipIterations:0,noSlipTolerance:1e-12,
      solverMemoryBytes:"134217728",contactWindows:true};
    var mapped=SimulationProfileSettings.options(profile,ApplicationSimulation.MUJOCO);
    check(mapped.integrator==2 && mapped.jacobian==NativeKitSimConstants.NKSIM_JACOBIAN_SPARSE && mapped.physicsSubsteps==8 && mapped.contactWindows==true &&
      memory(mapped)=="134217728","Portable options must map to native quantities exactly");
    var wide:SimulationProfile={backend:"mujoco",timestepSeconds:0.001,physicsSubsteps:1,solverMemoryBytes:"9007199254740993"};
    check(memory(SimulationProfileSettings.options(wide,ApplicationSimulation.MUJOCO))=="9007199254740993",
      "The adapter must preserve all solver-memory bits without floating-point conversion");
    var scene=CabinetScrewdrivingCell.scene(),project=scene.project;
    if (project==null) {
      var screws:Array<String> = [],steps=scene.missions[0].steps;
      for (step in steps) {
        var job=materia.project.SceneScrewInvocation.job(step.screw,steps);
        if (job==null) throw "Profile fixture lost its named screw job";
        screws.push(job.screw);
      }
      check(screws.length==2,"The profile fixture must retain both independently staged screws");
      project={dynamicParts:screws,motions:[]};scene.project=project;
    }
    project.simulation=profile;
    var generated=new ProjectArtifactLoader().load(SceneArtifact.encode(scene));
    check(generated.simulationProfile!=null && generated.simulationProfile.physicsSubsteps==8 && generated.simulationProfile.jacobian=="sparse",
      "Artifact loading must retain the saved numerical profile");
    var session=new ProjectDocumentSession(null,false);
    session.openGeneratedProject(generated,sys.FileSystem.fullPath("../../../machinekit/examples/cabinet-assembly/fastening.project.json"));
    profile.physicsSubsteps=99;
    var generatedProfile=generated.simulationProfile;
    if (generatedProfile==null) throw "Generated numerical profile missing";
    generatedProfile.physicsSubsteps=77;
    var installed=session.simulationProfile;
    check(installed!=null && installed.physicsSubsteps==8 && installed.jacobian=="sparse",
      "Document settings must be detached from generator and loader objects");
    var exposed=session.simulationProfile;
    if (exposed==null) throw "Session profile missing";
    exposed.physicsSubsteps=66;
    var independent=session.simulationProfile;
    check(independent!=null && independent.physicsSubsteps==8 && independent.jacobian=="sparse",
      "Public profile reads must be detached from live document settings");
    var simulation=new ApplicationSimulation(new RobotWorld(),ApplicationSimulation.MUJOCO);
    measured(simulation,session,0.001,8,8);
    simulation.clear();
    var overrides:nativekit.sim.SimWorldOptions={physicsSubsteps:3,noSlipIterations:0,jacobian:NativeKitSimConstants.NKSIM_JACOBIAN_DENSE};
    var overridden=new ApplicationSimulation(new RobotWorld(),ApplicationSimulation.MUJOCO,overrides);
    overrides.physicsSubsteps=2;overrides.jacobian=NativeKitSimConstants.NKSIM_JACOBIAN_SPARSE;
    // This fixture's drive loops require four substeps, above the authored floor.
    measured(overridden,session,0.001,3,4);
    var prepared=overridden.preparationTarget();
    measured(prepared,session,0.001,3,4);
    prepared.detachPreparedRobots();
    overridden.setTimestep(0.002);
    overridden.installPrepared(prepared,session.scene);
    check(overridden.timestep==0.001,"Background installation must retain its effective timestep");
    check(overridden.pending(session.sensors,session.scene),"A timestep edit during preparation must remain pending after installation");
    var installedClock=overridden.activeSession();
    if (installedClock==null) throw "Background installation lost its native session";
    var before=installedClock.simulationTime();overridden.step();
    check(Math.abs(installedClock.simulationTime()-before-0.001)<1e-12,
      "An installed background world must continue using its applied timestep while an edit is pending");
    overridden.clear();
    var explicit=new ApplicationSimulation(new RobotWorld(),ApplicationSimulation.MUJOCO);
    explicit.setTimestep(0.002);measured(explicit,session,0.002,8,8);explicit.clear();
    var mismatch=new ApplicationSimulation(new RobotWorld(),ApplicationSimulation.DETERMINISTIC);
    check(!mismatch.rebuild(session.sensors,session.scene,session) && mismatch.error!=null &&
      mismatch.error.indexOf("selected backend differs")>=0,"A saved MuJoCo profile must refuse a different backend");
    mismatch.clear();
    generated.simulationProfile=null;
    session.openGeneratedProject(generated,sys.FileSystem.fullPath("../../../machinekit/examples/cabinet-assembly/fastening.project.json"));
    check(session.simulationProfile==null,"Opening an unprofiled project must clear saved solver settings");
    check(simulation.rebuild(session.sensors,session.scene,session) && simulation.timestep==0.01,
      "An unprofiled project must restore the default timestep instead of inheriting the previous project");
    simulation.step();var defaultClock=simulation.activeSession();
    check(defaultClock!=null && Math.abs(defaultClock.simulationTime()-0.01)<1e-12,
      "Unprofiled native session timing must retain existing defaults");
    simulation.clear();session.dispose();
    var portable=app.MateriaProjectRunner.exportArtifact(sys.FileSystem.fullPath("../../../machinekit/examples/cabinet-assembly/physical-fastening.project.json"));
    var exported=SceneArtifact.decode(portable).project;
    if (exported==null || exported.simulation==null) throw "Source project export dropped its numerical profile";
    var physical=exported.simulation;
    check(physical.backend=="mujoco" && physical.timestepSeconds==0.002 && physical.physicsSubsteps==8 &&
      physical.noSlipIterations==8 && physical.noSlipTolerance==1e-12 && physical.contactWindows==true &&
      physical.solverMemoryBytes=="134217728" && exported.dynamicParts.length==2 &&
      exported.dynamicParts.indexOf("work/controller")>=0 && exported.dynamicParts.indexOf("work/controller-screw1")>=0,
      "Source publication must preserve generator physics alongside manifest-owned dynamic parts");
    sys.io.File.saveBytes("build/physical-reference-with-profile.mtrg",portable);
    Sys.println("Physical reference export: profile and both dynamic participants preserved (no physical fastening qualification).");
    Sys.println("Simulation profile: artifact/session isolation, actual native timing/substeps/windows, explicit overrides and background preparation passed.");
  }
}
