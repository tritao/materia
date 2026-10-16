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

/** Shared CAD-derived screw packets for a controller, backplate or full cabinet.
 * Preparing packets does not execute placement or complete the cabinet recipe.
 */
class CabinetScrewdrivingCell extends MachineAssembly {
  public final product=new CabinetProduct();
  public final work:MachineAssembly;
  public final screw=SocketHeadCapScrew.metric("M3",12);
  public final driver:ArmScrewdrivingTool;
  public final arm:CobotArm;
  public final presenter:ScrewPresenter;

  public function new(sleeveRadius:Float = 4,bothScrews:Bool=false,changer:Bool=false,?selectedModules:Array<String>,wholeCabinet:Bool=false) {
    super();
    if (wholeCabinet && (!bothScrews || !changer || selectedModules!=null)) throw "Whole cabinet needs the complete product and changer at process fidelity";
    var chosen=wholeCabinet ? product.modules : selectedModules;
    if (selectedModules!=null && !bothScrews) throw "Backplate preparation needs both screws per module";
    var count=wholeCabinet ? 20 : selectedModules==null ? (bothScrews ? 2 : 1) : selectedModules.length*2;
    driver=new ArmScrewdrivingTool(ScrewdriverBit.forSocketScrew(screw,45,sleeveRadius,0.03));
    if (changer && sleeveRadius!=4) throw "Cabinet changer reference needs its declared 4 mm sleeve";
    var tool:machinekit.robotics.ArmTool=changer ? new CabinetToolSet("driver",wholeCabinet ? CabinetToolSet.cabinetTools() : selectedModules==null ? null : CabinetToolSet.backplateTools()) : driver;
    arm=new CobotArm(Reach850,tool);
    include("arm",arm,AssemblyFrames.translation(0,0,220));
    addComponent("robotController",new RobotController(6,count,0,0),AssemblyFrames.translation(1000,600,0));
    for (i in 1...7) connectPorts('axis$i',"robotController",'axis$i','arm/driver$i',"bus");
    addComponent("tightening",new TighteningController([1]),AssemblyFrames.translation(1000,800,0));
    addComponent("vacuum",new VacuumGenerator(60,null,null,machinekit.screwdriving.ScrewdrivingInterfaces.vacuum()),
      AssemblyFrames.translation(1000,1100,0));
    var power=arm.port(changer ? "power" : "driverPower"),control=arm.port("driverControl"),air=arm.port(changer ? "vacuum" : "driverVacuum");
    connectPorts("tool-power","tightening","toolPower","arm/"+power.instanceId,power.portName);
    connectPorts("tool-control","tightening","tool","arm/"+control.instanceId,control.portName);
    connectPorts("tool-vacuum","vacuum","vacuum","arm/"+air.instanceId,air.portName);
    exposePort("mains","tightening","mains"); exposePort("control","tightening","control");
    exposePort("air","vacuum","air");
    if (changer) for (service in ["lock","air1","air2","signal","vacuumEnable"]) {
      var port=arm.port(service);exposePort("changer/"+service,"arm/"+port.instanceId,port.portName);
    }
    work=wholeCabinet ? product.assembly() : selectedModules==null ? product.controllerMountingAssembly(bothScrews ? [1,2] : [1]) : product.moduleMountingAssembly(selectedModules);
    include("work",work,AssemblyFrames.translation(0,-500,CabinetPlacementCell.TABLE_Z-12));
    addComponent("fixture",new CabinetParts("fixture","CUSTOM-PLACEMENT-FIXTURE",360,320,20),
      AssemblyFrames.translation(0,-500,CabinetPlacementCell.TABLE_Z-20));
    if (chosen==null) {
      presenter=addPresenter("presenter",-450,"input1");
      if (bothScrews) addPresenter("presenter2",-350,"input2");
    } else {
      var layout=new CabinetBackplateLayout(product),kit=new MachineAssembly(),hasKit=false;
      for (id in chosen) if (id!="controller") {
        var spec=[for (entry in product.moduleSpecs) if (entry.id==id) entry][0];
        var at=layout.presentation(id);at.z-=PartTray.SEAT_Z+CabinetBackplateLayout.CONTACT_GAP_MM;
        kit.include(id,new PartTray(1,1,spec.width,spec.depth,spec.width+28,spec.depth+20,"seat-"+id),at);hasKit=true;
      }
      if (hasKit) include("kit",kit);
      presenter=addPresenterAt("presenter",layout.presenterOrigin(0,wholeCabinet ? 20 : 12),"input1");
      for (i in 1...count) addPresenterAt(presenterId(i),layout.presenterOrigin(i,wholeCabinet ? 20 : 12),'input${i+1}');
    }
  }
  static function presenterId(index:Int):String return index==0 ? "presenter" : "presenter"+(index+1);
  function addPresenter(id:String,y:Float,input:String):ScrewPresenter
    return addPresenterAt(id,AssemblyFrames.translation(250,y,CabinetPlacementCell.TABLE_Z),input);
  function addPresenterAt(id:String,pose:materia.assembly.AssemblyRecord.AssemblyFrame,input:String):ScrewPresenter {
    var result=new ScrewPresenter(screw,false,false);
    result.addComponent("part-present",new machinekit.control.DigitalSensor("presence"));
    result.addMemberConnector("nest","sensor-head",Solids.axial(32,0,screw.length+5));
    result.addMate("presence-mount","fixed","nest","sensor-head","part-present","mount");
    include(id,result,pose);
    connectPorts(id+"-presence",id+"/part-present","signal","robotController",input);
    return result;
  }

  public static function scene(fullPhysical:Bool=false,changer:Bool=false,?selectedModules:Array<String>,wholeCabinet:Bool=false,planning:Bool=false):SceneArtifact.SceneArtifactData {
    if (wholeCabinet && (fullPhysical || !changer || selectedModules!=null)) throw "Whole cabinet supports only process-model fastening with its complete changer set";
    if (fullPhysical && selectedModules!=null) throw "Whole-backplate preparation uses process-model fastening";
    var modules=wholeCabinet ? new CabinetProduct().modules : selectedModules==null ? ["controller"] : selectedModules;
    var cell=new CabinetScrewdrivingCell(4,!fullPhysical,changer,selectedModules,wholeCabinet);
    var order=[for (module in modules) for (i in fullPhysical ? [1] : [1,2]) module+"-screw"+i];
    if (wholeCabinet) for (part in ["plate","cover"]) for (i in 1...5) order.push(part+"-screw"+i);
    // Explicit reference qualification for this simulated process model. Actual
    // cabinet joint limits remain absent from the product assembly recipe.
    var policies:Map<String,machinekit.screwdriving.FastenedAssembly.FasteningPolicy> = [];
    for (screw in order) policies.set(screw,{minimumDiameters:null,angleWindow:{minimum:fullPhysical ? 0.0 : 0.2,maximum:1.0},
      torqueTarget:{torqueNm:fullPhysical ? 0.012 : 2.15,
        source:fullPhysical ? "simulation-reference:cabinet-controller/M3/physical" :
          wholeCabinet ? "simulation-reference:cabinet-closure/M3" : selectedModules==null ? "simulation-reference:cabinet-controller/M3" : "simulation-reference:cabinet-backplate/M3"}});
    var found=machinekit.screwdriving.Fastenings.find(cell.work,policies).require();
    var candidates=[for (connection in found) if (order.indexOf(connection.screw.member)>=0) connection];
    candidates.sort((a,b) -> order.indexOf(a.screw.member)-order.indexOf(b.screw.member));
    if (candidates.length!=order.length) throw "Cabinet sequence lost its named screw connections";
    var scene=AssemblyPreview.scene(cell,wholeCabinet ? "cabinet-closure-prepared" : selectedModules==null ? "cabinet-controller-screw" : "cabinet-backplate-prepared",!planning,planning ? member -> StringTools.startsWith(member,"arm/link") ? machinekit.component.ComponentDetail.Envelope : machinekit.component.ComponentDetail.Preview : null);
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
    var fitted=cell.arm.tool;
    if (fitted==null || fitted.primaryFrame==null) throw "Controller screw cell needs its declared tool frame";
    var contact=fitted.workingFrameReference(fitted.primaryFrame);
    var initial=machinekit.robot.ToolAxisReach.solveFrame(state,joints,limits,pickup,ready,"arm/tool/"+contact.instanceId,contact.connectorName);
    if (initial == null) throw "Controller screw presenter has no initial full-frame arm pose";
    for (i in 0...6) state.setJoint('arm/j${i+1}',initial[i]);
    scene.assemblyState=state.record();
    scene.robotTools=machinekit.robot.RobotScene.robotTools(cell.arm.tool,"arm/tool");
    SceneArtifact.assignToolControllers(scene);
    var jobs=[for (index in 0...candidates.length) {
      var connection=candidates[index],nest=presenterId(index);
      ScrewdrivingScene.fromFastening(cell.work,connection,"work/",scene,
        nest+"/nest",nest+"/screw",nest+"/part-present",1,
        {runDownSpeed:fullPhysical ? 8 : 20,finalSpeed:fullPhysical ? 0.1 : 1,runDownTorqueLimit:fullPhysical ? 0.003 : 0.2,
          finalTorqueLimit:fullPhysical ? 0.02 : 2.15*1.3,
          maximumRunDownAngle:160,minimumStroke:2,maximumStroke:18},
        // Synthetic joint response: the 2.15 Nm catalog demonstration target is
        // reached 0.7 rad after snug, inside the declared reference window.
        // Neither the catalog maximum nor this stiffness qualifies a cabinet joint.
        {leadInMm:0.5,maximumAxisAngle:0.1,prevailingTorque:fullPhysical ? 0.0002 : 0.05,
          stiffnessNmPerRad:3,stripTorque:fullPhysical ? 0.025 : 2.15*1.5});
    }];
    var job=jobs[0];
    if (fullPhysical) job.physicalTightening={effectiveFrictionRadiusM:0.0003,spindleVelocityDampingNmPerRadps:0.2,
      depthToleranceM:0.0001,leadToleranceM:0.00005,torqueToleranceNm:0.002,maximumRundownTorqueNm:0.006,
      minimumClampN:10,maximumClampN:200,stableSeconds:0.2,timeoutSeconds:60,maximumSampleAgeSeconds:0.02,
      restAngularSpeedRadps:0.01,restAxialSpeedMps:1e-6,reverseToleranceRad:0.02};
    if (fullPhysical) {
      var motion=scene.machineMotion;
      if (motion==null) {motion={belts:[]};scene.machineMotion=motion;}
      // Explicit assumed hard-contact reference, independent of actuator type.
      // These values are not supplier calibration of the cabinet joint.
      motion.contacts=[for (id in [job.screw,job.clamped,"work/controller-support1","work/controller-support2"])
        {occurrence:id,surface:{friction:[0.15,0.0,0.0],frictionDimensions:3,contactTimeConstant:0.0005,
          contactDampingRatio:1.0,filter:materia.project.SceneContactFilter.Layers}}];
    }
    ScrewdrivingScene.stage(scene,[for (index in 0...jobs.length)
      {body:jobs[index].screw,template:presenterId(index)+"/screw",like:jobs[index].screw}]);
    if (fullPhysical) {
      machinekit.assembly.AssemblyStaging.freeAtCurrentPose(scene,[job.clamped]);
      scene.project={dynamicParts:[job.screw,job.clamped],motions:[],simulation:{backend:"mujoco",timestepSeconds:0.002,
        physicsSubsteps:8,integrator:"default",noSlipIterations:8,noSlipTolerance:1e-12,
        solverMemoryBytes:"134217728",contactWindows:true}};
    }
    // Cabinet planning uses the shared process owner after geometric engagement.
    // Planning pickup and entry use canonical attachment events; no parallel
    // physics session or helical/clamp-force dynamics belongs to that gate.
    var engagement:materia.project.SceneArtifact.SceneArtifactScrewEngagement=fullPhysical ?
      {mode:materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalTightening,
        maximumAxialForceN:200,threadStiffnessNPerM:1e7} :
      {mode:materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.ProcessModel};
    scene.missions=[{controllerId:"robotController",steps:[for (planned in jobs) {kind:"screw",screw:materia.project.SceneScrewInvocation.ScrewInvocation.Single(planned)}],
      screwEngagement:engagement}];
    return scene;
  }
  public static function physicalPreview():Bytes return SceneArtifact.encode(scene(true));
  public static function preview():Bytes return SceneArtifact.encode(scene());
}
