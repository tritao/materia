import haxe.io.Bytes;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.AssemblyPreview;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import machinekit.control.RobotController;
import machinekit.screwdriving.ArmScrewdrivingTool;
import machinekit.screwdriving.ScrewdriverBit;
import machinekit.screwdriving.TighteningController;
import machinekit.screwdriving.ScrewPresenter;
import machinekit.screwdriving.ScrewdrivingScene;
import machinekit.standard.SocketHeadCapScrew;
import machinekit.pneumatic.VacuumGenerator;
import machinekit.component.Solids;
import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;

/** Reference screw operation on a declared, already seated controller.
 * Qualification is simulation-only; it cannot complete the cabinet recipe.
 */
class CabinetScrewdrivingCell extends MachineAssembly {
  public final product=new CabinetProduct();
  public final work:MachineAssembly;
  public final screw=SocketHeadCapScrew.metric("M3",12);
  public final driver:ArmScrewdrivingTool;
  public final arm:CobotArm;
  public final presenter:ScrewPresenter;

  public function new(sleeveRadius:Float = 4) {
    super();
    driver=new ArmScrewdrivingTool(ScrewdriverBit.forSocketScrew(screw,45,sleeveRadius,0.03));
    arm=new CobotArm(Reach850,driver);
    include("arm",arm,AssemblyFrames.translation(0,0,220));
    addComponent("robotController",new RobotController(6,1,0,0),AssemblyFrames.translation(1000,600,0));
    for (i in 1...7) connectPorts('axis$i',"robotController",'axis$i','arm/driver$i',"bus");
    addComponent("tightening",new TighteningController([1]),AssemblyFrames.translation(1000,800,0));
    addComponent("vacuum",new VacuumGenerator(60,null,null,machinekit.screwdriving.ScrewdrivingInterfaces.vacuum()),
      AssemblyFrames.translation(1000,1100,0));
    connectPorts("tool-power","tightening","toolPower","arm/tool/driver/body","power");
    connectPorts("tool-control","tightening","tool","arm/tool/driver/body","control");
    connectPorts("tool-vacuum","vacuum","vacuum","arm/tool/driver/body","vacuum");
    exposePort("mains","tightening","mains"); exposePort("control","tightening","control");
    exposePort("air","vacuum","air");
    work=product.controllerMountingAssembly([1]);
    include("work",work,AssemblyFrames.translation(0,-500,CabinetPlacementCell.TABLE_Z-12));
    addComponent("fixture",new CabinetParts("fixture","CUSTOM-PLACEMENT-FIXTURE",360,320,20),
      AssemblyFrames.translation(0,-500,CabinetPlacementCell.TABLE_Z-20));
    presenter=new ScrewPresenter(screw,false);
    presenter.addComponent("part-present",new machinekit.control.DigitalSensor("presence"));
    presenter.addMemberConnector("nest","sensor-head",Solids.axial(32,0,screw.length+5));
    presenter.addMate("presence-mount","fixed","nest","sensor-head","part-present","mount");
    include("presenter",presenter,AssemblyFrames.translation(250,-450,CabinetPlacementCell.TABLE_Z));
    connectPorts("presenter-presence","presenter/part-present","signal","robotController","input1");
  }

  public static function scene():SceneArtifact.SceneArtifactData {
    var cell=new CabinetScrewdrivingCell();
    // Explicit reference qualification for this simulated process model. Actual
    // cabinet joint limits remain absent from the product assembly recipe.
    var policies:Map<String,machinekit.screwdriving.FastenedAssembly.FasteningPolicy> = [];
    policies.set("controller-screw1",{minimumDiameters:null,angleWindow:{minimum:0.2,maximum:1.0},
      torqueTarget:{torqueNm:2.15,source:"simulation-reference:cabinet-controller/M3"}});
    var found=machinekit.screwdriving.Fastenings.find(cell.work,policies).require();
    var candidates=[for (connection in found) if (connection.screw.member == "controller-screw1") connection];
    if (candidates.length != 1) throw "Controller screw sequence needs one named connection";
    var scene=AssemblyPreview.scene(cell,"cabinet-controller-screw");
    var definition=scene.assemblyDefinition;
    if (definition == null) throw "Controller screw cell lost its CAD assembly";
    var state=new AssemblyState(definition);
    var ready=cell.arm.ready();
    for (i in 0...6) state.setJoint('arm/j${i+1}',ready[i]);
    var pickup=AssemblyFrames.compose(state.worldPose("presenter/screw"),cell.screw.driveFrame());
    var direction=AssemblyFrames.transformVector(pickup,0,0,1);
    pickup.x-=direction.x*40; pickup.y-=direction.y*40; pickup.z-=direction.z*40;
    var joints=[for (i in 1...7) 'arm/j$i'];
    var limits:Array<{lower:Float,upper:Float}> = [];
    for (id in joints) {
      var matches=[for (joint in definition.joints) if (joint.id == id) joint];
      if (matches.length != 1 || matches[0].limits == null || matches[0].limits.lower == null || matches[0].limits.upper == null)
        throw 'Controller screw arm has no bounded joint $id';
      limits.push({lower:cast matches[0].limits.lower,upper:cast matches[0].limits.upper});
    }
    var initial=machinekit.robot.ToolAxisReach.solveFrame(state,joints,limits,pickup,ready,"arm/tool/driver/carrier","tcp");
    if (initial == null) throw "Controller screw presenter has no initial full-frame arm pose";
    for (i in 0...6) state.setJoint('arm/j${i+1}',initial[i]);
    scene.assemblyState=state.record();
    scene.robotTools=machinekit.robot.RobotScene.robotTools(cell.arm.tool,"arm/tool");
    SceneArtifact.assignToolControllers(scene);
    var connection=candidates[0];
    var job=ScrewdrivingScene.fromFastening(cell.work,connection,"work/",scene,
      "presenter/nest","presenter/screw","presenter/part-present",1,
      {runDownSpeed:20,finalSpeed:1,runDownTorqueLimit:0.2,finalTorqueLimit:2.15*1.3,
        maximumRunDownAngle:160,minimumStroke:2,maximumStroke:18},
      // Synthetic joint response: the 2.15 Nm catalog demonstration target is
      // reached 0.7 rad after snug, inside the declared reference window.
      // Neither the catalog maximum nor this stiffness qualifies a cabinet joint.
      {leadInMm:0.5,maximumAxisAngle:0.1,prevailingTorque:0.05,stiffnessNmPerRad:3,stripTorque:2.15*1.5});
    ScrewdrivingScene.stage(scene,[{body:job.screw,template:"presenter/screw",like:job.screw}]);
    scene.missions=[{controllerId:"robotController",steps:[{kind:"screw",screw:materia.project.SceneScrewInvocation.ScrewInvocation.Single(job)}],
      screwEngagement:{mode:materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread,
        maximumAxialForceN:200,threadStiffnessNPerM:1e7}}];
    return scene;
  }
  public static function preview():Bytes return SceneArtifact.encode(scene());
}
