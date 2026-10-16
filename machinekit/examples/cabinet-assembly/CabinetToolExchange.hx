import haxe.Int64;
import cadbridge.AssemblySimulationBridge;
import cadbridge.AssemblySimulationBridge.AssemblyPhysicalData;
import cadbridge.CellCollisionSnapshot;
import collisionkit.native.NativeCollisionWorld;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import robotkit.planning.KinematicCell;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;
import robotkit.tool.SimulatedChangerLock;
import cadkit.modeling.AssemblyState;
import materia.project.SceneArtifact;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;

typedef CabinetExchangePart = {id:String,hulls:Array<Array<Float>>,pose:Transform3};
typedef CabinetExchangeAssets = {
  scene:SceneArtifact.SceneArtifactData,physical:AssemblyPhysicalData,
  main:Array<CabinetExchangePart>,gripper:Array<CabinetExchangePart>,driver:Array<String>,
  gripperMountTtcp:Transform3,design:machinekit.robotics.EndEffectorSet
};

/** Actual CAD tool bodies and full-arm joint certificates in one planning
 * scene. Source CAD mates describe design; this owner's attachments describe
 * which tool is on the robot or in its dock at each instant.
 */
class CabinetToolExchange {
  public final assets:CabinetExchangeAssets;
  public final planner:CabinetPathPlanner;
  public final cell:KinematicCell;
  public final runtime:cadbridge.EndEffectorRuntimeBridge.EndEffectorChangerRuntimeBundle;
  public var active(default,null):Null<String> = "gripper";
  final lock:SimulatedChangerLock;
  final driverRoot="arm/tool/tool/half";
  final gripperRoot="gripper/half";
  final master="arm/tool/robot/master";
  final flange="arm/toolFlange";
  final moving:Array<String> = [];
  final groups:Map<String,Array<CabinetExchangePart>> = [];
  final roots:Map<String,String> = [];
  final known:Map<String,Bool> = [];
  final screws:Array<String> = [];
  final docks:Map<String,Transform3> = [];
  final collar:Array<Array<Float>>;
  final reference:Array<Float>;
  final flangeTcoupling:Transform3;
  final halfMate:Transform3;
  var docking:Null<String>;

  public static function prepare():CabinetExchangeAssets {
    var scene=CabinetScrewdrivingCell.scene(false,true),physical=CabinetPathPlanner.physicalData(scene);
    var gripper=CabinetToolSet.tool(new machinekit.robotics.RobotFlange(50),"gripper");
    var tooling=new machinekit.assembly.MachineAssembly();tooling.include("gripper",gripper);
    tooling.addComponent("gripperAir",new machinekit.pneumatic.AirSupply(CabinetPlacementCell.GRIPPER_PRESSURE_PA),AssemblyFrames.translation(1000,0,0));
    var inlet=gripper.port("air1");
    tooling.connectPorts("gripper-air","gripperAir","air","gripper/"+inlet.instanceId,inlet.portName);
    for (name in gripper.portNames()) if (name!="air1") {
      var port=gripper.port(name);tooling.exposePort(name,"gripper/"+port.instanceId,port.portName);
    }
    var gripScene=machinekit.assembly.AssemblyPreview.scene(tooling,"cabinet-parked-gripper");
    var gripPhysical=CabinetPathPlanner.physicalData(gripScene);
    var toolRoot="arm/tool/tool/half";
    var detached=AssemblySimulationBridge.subtree(scene.assemblyDefinition,toolRoot,scene.assemblyState);
    return {scene:scene,physical:physical,main:parts(scene,physical,""),
      gripper:[for (part in parts(gripScene,gripPhysical,"")) if (StringTools.startsWith(part.id,"gripper/")) part],
      driver:detached.occurrences,gripperMountTtcp:metric(gripper.memberConnectorFrame("half","master")).compose(metric(gripper.mountTFrame("contact").raw())),
      design:CabinetToolSet.reference(new machinekit.robotics.RobotFlange(50))};
  }
  static function parts(scene:SceneArtifact.SceneArtifactData,physical:AssemblyPhysicalData,prefix:String):Array<CabinetExchangePart> {
    var flat=AssemblyDefinitionFlattener.flatten(scene.assemblyDefinition),state=new AssemblyState(scene.assemblyDefinition,scene.assemblyState);
    return [for (o in flat.occurrences) {
      var definition=[for (d in flat.definitions) if (d.id==o.definition) d][0];
      var data=[for (p in physical.parts) if (p.id==o.definition) p][0];
      {id:prefix+o.id,pose:metric(state.worldPose(o.id)),
        hulls:[for (piece in AssemblySimulationBridge.collisionPieces(o.id,definition,data)) [for (v in piece) v*scene.metresPerUnit]]};
    }];
  }
  public function new(assets:CabinetExchangeAssets,?observedController:Transform3) {
    this.assets=assets;planner=new CabinetPathPlanner(assets.scene,assets.physical);
    for (part in assets.main) known.set(part.id,true);
    roots.set("driver",driverRoot);roots.set("gripper",gripperRoot);
    groups.set("driver",[for (part in assets.main) if (assets.driver.indexOf(part.id)>=0) part]);
    groups.set("gripper",assets.gripper);
    for (step in assets.scene.missions[0].steps) {
      var job=materia.project.SceneScrewInvocation.job(step.screw,assets.scene.missions[0].steps);
      if (job!=null) screws.push(job.screw);
    }
    reference=planner.coordinates();
    var state=planner.state;
    var nominal=metric(state.worldPose("work/controller"));
    var observed=observedController==null ? nominal : observedController;
    if (observed.translation.sub(nominal.translation).norm()>0.0005 || observed.rotation.angularDistance(nominal.rotation)>0.02)
      throw "Controller seating observation is outside the retained placement gate tolerances";
    var coupling=metric(state.worldConnector(master,"tool"));
    flangeTcoupling=metric(state.worldConnector(flange,"face")).inverse().compose(coupling);
    halfMate=metric(state.worldPose(driverRoot)).inverse().compose(metric(state.worldConnector(driverRoot,"master")));
    var contact=metric(state.worldConnector("work/controller","grasp"));
    contact=new Transform3(contact.translation,new Quat(1,0,0,0));
    var desired=contact.compose(assets.gripperMountTtcp.inverse()).compose(halfMate).compose(flangeTcoupling.inverse());
    var robot=new CabinetPlanningRobot(assets.scene);
    if (!robot.solveFlange(source(desired))) throw "Seated-placement gripper pose is outside actual arm reach";
    var initial=robot.coordinates();for (i in 0...6) state.setJoint('arm/j${i+1}',initial[i]);state.forwardKinematics();
    docks.set("gripper",new Transform3(new Vec3(0.4,-0.15,0.5),new Quat(1,0,0,0)));
    docks.set("driver",new Transform3(new Vec3(0.3,0.15,0.55),new Quat(1,0,0,0)));
    var dock=new CabinetToolDock(),facet=machinekit.component.CollisionHullFacet.of(dock);
    if (facet==null) throw "Dock lost its authored CAD solids";
    collar=[for (piece in facet.hulls) [for (v in piece) v*0.001]];
    cell=new KinematicCell(new NativeCollisionWorld(),0.001);
    try {
      for (part in assets.main) {
        var driver=assets.driver.indexOf(part.id)>=0;
        var pose=driver ? part.pose : metric(state.worldPose(part.id));
        var arm=StringTools.startsWith(part.id,"arm/") && !driver;
        cell.add(part.id,part.id=="work/controller" ? observed : pose,part.hulls,!arm && !driver && screws.indexOf(part.id)<0);
        if (arm) moving.push(part.id);
      }
      for (part in assets.gripper) cell.add(part.id,part.pose,part.hulls);
      for (id in ["gripper","driver"]) {
        var root=roots.get(id),origin=cell.pose(root);
        for (part in groups.get(id)) if (part.id!=root)
          cell.attach(part.id,root,Transform3.identity(),origin.inverse().compose(cell.pose(part.id)),0.0002,0.001);
        cell.add("dock/"+id,docks.get(id),collar,true);
      }
      cell.observe(driverRoot,docks.get("driver"));
      cell.attach(driverRoot,"dock/driver",halfMate,halfMate,0.0002,0.001);
      var masterMate=metricConnector(master,"tool");
      cell.observe(gripperRoot,cell.pose(master).compose(masterMate).compose(halfMate.inverse()));
      cell.attach(gripperRoot,master,halfMate,masterMate,0.0002,0.001);
      lock=new SimulatedChangerLock("gripper","cabinet-exchange");
      runtime=cadbridge.EndEffectorRuntimeBridge.toChangerRuntimeFromDesign(assets.design,"contact","gripper",now(),Int64.ofInt(100000000),null,lock);
      planner.observeScene(observations,policy,synchronize);
    } catch (error:Dynamic) {cell.dispose();throw error;}
  }
  function metricConnector(member:String,name:String):Transform3
    return metric(planner.state.worldPose(member)).inverse().compose(metric(planner.state.worldConnector(member,name)));
  function now():Int64 return Int64.fromFloat(cell.timeSeconds*1e9);
  function synchronize(dt:Float):Void {
    cell.observeAll([for (id in moving) {id:id,pose:metric(planner.state.worldPose(id))}]);
    if (dt>0) cell.wait(dt);
  }
  function observations(base:CellCollisionSnapshot,q:Array<Float>):CellCollisionSnapshot {
    var hulls=[for (hull in base.hulls) if (assets.driver.indexOf(hull.member)<0 &&
      (StringTools.startsWith(hull.member,"arm/") || screws.indexOf(hull.member)>=0 || !known.exists(hull.member))) hull];
    for (part in assets.main) if (!StringTools.startsWith(part.id,"arm/") && screws.indexOf(part.id)<0) for (i in 0...part.hulls.length)
      hulls.push(CellCollisionSnapshot.observation(part.id+"/observed/"+i,
        robotkit.collision.CollisionSceneBuilder.CollisionOwner.Fixture,part.hulls[i],cell.pose(part.id),false,part.id));
    var carrier=planner.carrierLink(flange),world=planner.carrierPose(flange,planner.coordinates());
    for (id in ["gripper","driver"]) for (part in groups.get(id)) {
      var attached=active==id,pose=cell.pose(part.id);
      for (i in 0...part.hulls.length) hulls.push(CellCollisionSnapshot.observation(part.id+"/exchange/"+i,
        attached ? robotkit.collision.CollisionSceneBuilder.CollisionOwner.Held("cabinet-planning",carrier) :
          robotkit.collision.CollisionSceneBuilder.CollisionOwner.Fixture,
        part.hulls[i],attached ? world.inverse().compose(pose) : pose,attached,part.id));
    }
    for (id in ["gripper","driver"]) for (i in 0...collar.length)
      hulls.push(CellCollisionSnapshot.observation('dock/$id/$i',robotkit.collision.CollisionSceneBuilder.CollisionOwner.Fixture,
        collar[i],docks.get(id),false,"dock/"+id));
    var result=new CellCollisionSnapshot(base.controller,base.root,[],hulls);
    for (part in base.parts) if (screws.indexOf(part.member)>=0) result.part(part);
    return result;
  }
  function policy(scene:robotkit.collision.CollisionSceneBuilder):Void {
    for (id in ["gripper","driver"]) {
      // Internal coordinates are held for air/dock motion: the mounted tool
      // is one rigid compound. Its named parts still collide with everything
      // outside that compound. Contact/process owners qualify configuration changes.
      if (active==id) {
        var contacts=scene.contacts([for (part in groups.get(id)) part.id]);
        for (i in 0...contacts.length) for (j in i+1...contacts.length)
          scene.pair(contacts[i],contacts[j],CollisionPairRule.Allow,CollisionPairStatus.DeclaredContact,0);
      }
      for (a in scene.contacts([roots.get(id)])) for (b in scene.contacts(["dock/"+id]))
        scene.pair(a,b,CollisionPairRule.Touch,CollisionPairStatus.DeclaredContact,0);
      if (active==id || docking==id) for (a in scene.contacts([roots.get(id)])) for (b in scene.contacts([master]))
        scene.pair(a,b,CollisionPairRule.Allow,CollisionPairStatus.DeclaredContact,0);
    }
  }
  function moveCoupling(target:Transform3):Void {
    var robot=new CabinetPlanningRobot(assets.scene);
    function prepare(from:Array<Float>,goal:Transform3,depth:Int):Array<{pose:Transform3,q:Array<Float>}> {
      var flangeGoal=goal.compose(halfMate).compose(flangeTcoupling.inverse());
      robot.setCoordinates(from);
      if (!robot.solveFlange(source(flangeGoal))) throw "Dock target is outside actual arm reach";
      var end=robot.coordinates();
      if (!planner.certify(end,end)) {
        // A reachable endpoint can have an obstructed elbow configuration.
        // Try the actual source reference branch before refusing the target.
        robot.setCoordinates(reference);
        if (!robot.solveFlange(source(flangeGoal))) throw "Dock target has no alternative reference IK solution";
        end=robot.coordinates();
        if (!planner.certify(end,end)) throw 'Dock endpoint blocked at ${goal.translation.toArray()}: ${planner.failure}';
      }
      if (planner.certify(from,end)) return [{pose:goal,q:end}];
      var reason=planner.failure;
      if (!planner.certify(from,from)) throw 'Dock start blocked: ${planner.failure}';
      if (depth>=6) throw 'Dock path could not be certified: $reason';
      // A joint chord may cut across a nearby fixture. Refine the Cartesian
      // approach, then certify every resulting joint chord before any playback.
      var start=planner.memberPose(master,from).compose(metricConnector(master,"tool")).compose(halfMate.inverse());
      var middle=new Transform3(start.translation.add(goal.translation).scale(0.5),goal.rotation);
      var first=prepare(from,middle,depth+1);
      return first.concat(prepare(first[first.length-1].q,goal,depth+1));
    }
    var waypoints:Array<{pose:Transform3,q:Array<Float>}>;
    try waypoints=planner.withCollisionChecks(() -> prepare(planner.coordinates(),target,0)) catch (error:Dynamic)
      throw 'Dock path (active=$active, docking=$docking, target=${target.translation.toArray()}): $error';
    for (waypoint in waypoints) {
      var motion=planner.edgeMotion(waypoint.q,[for (_ in 0...6) 1.0],() -> null,[for (_ in 0...6) 0.5]);
      for (_ in 0...100000) {if (motion.completed() || motion.failure()!=null) break;motion.update(0.02);}
      if (!motion.completed()) throw 'Dock joint playback failed: ${motion.failure()}';
    }
  }
  public function run():Void {
    planner.withCollisionChecks(() -> {runExchange();return true;});
  }
  function runExchange():Void {
    if (active!="gripper") throw "Exchange needs the seated-placement gripper";
    var initial=cell.pose(gripperRoot);
    moveCoupling(new Transform3(initial.translation.add(new Vec3(0,0,0.08)),initial.rotation));
    var dock=docks.get("gripper");
    moveCoupling(dock.compose(new Transform3(new Vec3(0,-0.1,0),Quat.identity())));
    moveCoupling(dock);
    lock.lock(now());runtime.transaction.begin("driver",now(),"cabinet-exchange");runtime.transaction.confirmUnlocked(now());
    cell.attach(gripperRoot,"dock/gripper",halfMate,halfMate,0.0002,0.001);
    lock.detachTool(now());runtime.transaction.confirmDetached(now());
    active=null;docking="gripper";planner.observationsChanged();
    moveCoupling(dock.compose(new Transform3(new Vec3(0,0,-0.05),Quat.identity())));
    docking=null;planner.observationsChanged();
    dock=docks.get("driver");
    moveCoupling(dock.compose(new Transform3(new Vec3(0,0,-0.05),Quat.identity())));
    docking="driver";planner.observationsChanged();moveCoupling(dock);
    cell.attach(driverRoot,master,halfMate,metricConnector(master,"tool"),0.0002,0.001);
    lock.attachTool("driver",now());runtime.transaction.confirmAttached(now());runtime.transaction.confirmLocked(now());
    active="driver";docking=null;planner.observationsChanged();
    // The payload adapter is wider than the collar bore: withdraw through
    // its open side before lifting, rather than pulling the plate through it.
    var departure=dock.compose(new Transform3(new Vec3(0,-0.1,0),Quat.identity()));
    moveCoupling(departure);
    moveCoupling(departure.compose(new Transform3(new Vec3(0,0,-0.05),Quat.identity())));
  }
  /** Return from the dock through certified approach segments to the actual
   * first presenter standoff. This is motion, not a reset to source coordinates.
   */
  public function approachFastening():Void {
    planner.withCollisionChecks(() -> {approachPresenter();return true;});
  }
  function approachPresenter():Void {
    if (active!="driver") throw "Fastening approach requires the picked driver";
    var start=[for (part in assets.main) if (part.id==driverRoot) part][0];
    // Keep the dock attitude until the full driver has cleared the collar.
    // Rotating as soon as the half clears sweeps its long body back into it.
    var front=docks.get("driver").compose(new Transform3(new Vec3(0,-0.35,-0.05),Quat.identity()));
    moveCoupling(front);
    moveCoupling(new Transform3(front.translation,start.pose.rotation));
    moveCoupling(start.pose);
  }
  /** Canonical executed pose, including the captured changer mating residual. */
  public function worldPose(member:String):Transform3 return cell.pose(member);
  public function toolFrame():Transform3 {
    if (active!="driver" || cell.parent(driverRoot)!=master) throw "Fastening requires the picked driver";
    var at=assets.scene.robotTools[0].contact;
    return cell.pose(at.occurrence).compose(metricConnector(at.occurrence,at.connector));
  }
  /** Physics owns loose screw observations until accepted process attachment. */
  public function observeScrews(contact:CabinetDriverContact):Void {
    var observations=[];
    for (id in screws) if (cell.parent(id)==null && contact.bodies.exists(id))
      observations.push({id:id,pose:contact.partPose(id)});
    cell.observeAll(observations);
  }
  public function attachScrew(job:materia.project.SceneScrewDefinition.SceneScrew,pose:Transform3):Void {
    if (screws.indexOf(job.screw)<0 || cell.parent(job.screw)!=null) throw "Screw attachment needs a newly accepted declared screw";
    cell.observe(job.screw,pose);
    cell.attach(job.screw,job.frame,Transform3.identity(),cell.pose(job.frame).inverse().compose(pose),0.0002,0.001);
  }
  public function dispose():Void cell.dispose();
  public static function metric(p:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3
    return new Transform3(new Vec3(p.x*0.001,p.y*0.001,p.z*0.001),new Quat(p.qx,p.qy,p.qz,p.qw));
  static function source(p:Transform3):materia.assembly.AssemblyRecord.AssemblyFrame
    return {x:p.translation.x*1000,y:p.translation.y*1000,z:p.translation.z*1000,qx:p.rotation.x,qy:p.rotation.y,qz:p.rotation.z,qw:p.rotation.w};
}
