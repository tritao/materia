import cadbridge.CadKinematicCell;
import collisionkit.native.NativeCollisionWorld;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;

/** Uses production cabinet CAD solids; no BRep rendering or physics engine. */
class ControllerPlanningTests {
  static function point(x:Float,y:Float,z:Float):Transform3 return new Transform3(new Vec3(x,y,z),Quat.identity());
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function rejects(action:Void->Void,message:String):Void {
    var refused=false;try action() catch (_:Dynamic) refused=true;check(refused,message);
  }
  static function box(r:Float):Array<Array<Float>> return [[for (a in [-1,1]) for (b in [-1,1]) for (c in [-1,1]) for (v in [a*r,b*r,c*r]) v]];
  static function main():Void {
    if (Sys.args().length==1 && Sys.args()[0]=="--paths") {checkPaths();return;}
    var product=new CabinetProduct(),assembly=product.controllerMountingAssembly([]),definition=assembly.definition();
    var cell=CadKinematicCell.build(definition,0.001,new NativeCollisionWorld(),[],0);
    try {
      // The actual first controller hole is x=-130 mm, y=65 mm. A 1 mm
      // square gauge passes through flange, support bore and backplate bore.
      cell.add("gauge",point(-0.13,0.065,0.04),box(0.0005));
      cell.translate("gauge",point(-0.13,0.065,0.01),1,0.00025);
      check(Math.abs(cell.pose("gauge").translation.z-0.01)<1e-12,"Actual CAD holes must remain open in the planning scene");
      cell.dispose();
    } catch (error:Dynamic) {cell.dispose();throw error;}
    var blocked=CadKinematicCell.build(definition,0.001,new NativeCollisionWorld(),[],0);
    try {
      blocked.add("gauge",point(-0.127,0.065,0.04),box(0.0005));
      rejects(() -> blocked.translate("gauge",point(-0.127,0.065,0.01),1,0.00025),
        "An offset gauge must hit actual flange/support material");
      check(blocked.pose("gauge").translation.z>0.01,"Blocked geometry must stop before the target");
      blocked.dispose();
    } catch (error:Dynamic) {blocked.dispose();throw error;}
    var moving=CadKinematicCell.build(definition,0.001,new NativeCollisionWorld(),["controller"],0);
    try {
      moving.allowInterface("controller","controller-support1");moving.allowInterface("controller","controller-support2");
      var before=moving.pose("controller");
      moving.translate("controller",new Transform3(before.translation.add(new Vec3(0,0,0.05)),before.rotation),1,0.001);
      check(moving.timeSeconds>0.99 && Math.abs(moving.pose("controller-support1").translation.z-0.015)<1e-12,
        "Moving module must preserve the actual prepared supports and continuous clock");
      moving.dispose();
    } catch (error:Dynamic) {moving.dispose();throw error;}
    checkDriverReach(product);
    Sys.println("Cabinet planning CAD: through-hole passage, surrounding material refusal, module motion and actual arm/socket reach passed.");
    checkPaths();
  }
  static function checkDriverReach(product:CabinetProduct):Void {
    var robot=new CabinetPlanningRobot();
    var screw=machinekit.standard.SocketHeadCapScrew.metric("M3",12);
    var work=product.controllerMountingAssembly(),poses=work.solvedPoses();
    var origin=materia.assembly.AssemblyFrames.translation(0,-500,CabinetPlacementCell.TABLE_Z-12);
    for (i in 1...3) {
      var body=poses.get('controller-screw$i');
      if (body==null) throw "Planning fastening lost the actual CAD seat";
      var socket=materia.assembly.AssemblyFrames.compose(origin,materia.assembly.AssemblyFrames.compose(body,screw.driveFrame()));
      var master=materia.assembly.AssemblyFrames.compose(socket,materia.assembly.AssemblyFrames.inverse(robot.driverMountTtcp));
      var solved=robot.solveDriverSocket(socket);
      check(solved,'Controller screw $i socket must be reachable with the actual driver TCP and arm limits');
      var actual=robot.flange();
      var error=Math.sqrt(Math.pow(actual.x-master.x,2)+Math.pow(actual.y-master.y,2)+Math.pow(actual.z-master.z,2));
      check(error<0.005,"Independent FK must agree with the requested flange pose within 5 micrometres");
      check(new Quat(actual.qx,actual.qy,actual.qz,actual.qw).angularDistance(new Quat(master.qx,master.qy,master.qz,master.qw))<0.00005,
        "Independent FK must preserve full socket orientation");
    }
    var impossible=materia.assembly.AssemblyFrames.translation(5000,0,5000);
    var before=robot.coordinates();
    check(!robot.solveFlange(impossible),
      "An unreachable cabinet target must be refused");
    impossible.x=Math.NaN;check(!robot.solveFlange(impossible),"A nonfinite target must be refused");
    for (i in 0...before.length) check(robot.coordinates()[i]==before[i],"A failed IK solve must preserve the last accepted arm state");
  }

  static function checkPaths():Void {
    var scene=CabinetScrewdrivingCell.scene(),planner=new CabinetPathPlanner(scene);
    var state=new cadkit.modeling.AssemblyState(scene.assemblyDefinition,scene.assemblyState);
    var start=[for (i in 1...7) state.joint('arm/j$i')];
    check(planner.certify(start,start), 'Initial robot clearance: ${planner.failure}');
    var job=materia.project.SceneScrewInvocation.job(scene.missions[0].steps[0].screw,scene.missions[0].steps);
    if (job==null) throw "Cabinet path test lost its actual job";
    var pick=job.pickup;if (pick==null) throw "Cabinet path test lost its actual pickup frame";
    var presenter=state.worldPose(job.presenter),screwPose=state.worldPose(job.screw);
    var pickup=materia.assembly.AssemblyFrames.compose(presenter,{x:pick.x*1000,y:pick.y*1000,z:pick.z*1000,
      qx:pick.qx,qy:pick.qy,qz:pick.qz,qw:pick.qw});
    var robot=new CabinetPlanningRobot();
    check(robot.solveDriverSocket(pickup),"Actual first presenter must be reachable");
    var contact=robot.coordinates();
    check(planner.certify(start,contact,job.screw),'Pickup path clearance: ${planner.failure}');
    // The contact pickup/retract section remains the physical primitive.
    // This declares its nominal post-retract planning boundary; it is not a
    // substitute for measured seal/engagement evidence from that owner.
    var initialTcp=state.worldConnector("arm/tool/driver/carrier","tcp");
    var handoff=new Transform3(new Vec3((screwPose.x+initialTcp.x-pickup.x)*0.001,
      (screwPose.y+initialTcp.y-pickup.y)*0.001,(screwPose.z+initialTcp.z-pickup.z)*0.001),
      new Quat(screwPose.qx,screwPose.qy,screwPose.qz,screwPose.qw));
    planner.carry(job.screw,handoff,start);
    var work=state.worldPose(job.frame);
    var entry=materia.assembly.AssemblyFrames.compose(work,{x:job.entry.x*1000,y:job.entry.y*1000,z:job.entry.z*1000,
      qx:job.entry.qx,qy:job.entry.qy,qz:job.entry.qz,qw:job.entry.qw});
    var axis=materia.assembly.AssemblyFrames.transformVector(entry,0,0,1);
    entry.x-=axis.x*40;entry.y-=axis.y*40;entry.z-=axis.z*40;
    check(robot.solveDriverSocket(entry),"Actual work approach must be reachable");
    var atWork=robot.coordinates();
    check(planner.certify(start,atWork,job.screw),'Held air-travel clearance: ${planner.failure}');
    var socket=metric(work).compose(processkit.screwdriving.ScrewScenePlan.frame(job.seat));
    planner.observeScrew(job.screw,socket.compose(processkit.screwdriving.ScrewScenePlan.frame(job.socket).inverse()));
    check(planner.certify(atWork,atWork),"Updated first-screw geometry must preserve work-approach clearance");
    var second=materia.project.SceneScrewInvocation.job(scene.missions[0].steps[1].screw,scene.missions[0].steps);
    if (second==null) throw "Cabinet path lost the second actual screw";
    var pick2=second.pickup;if (pick2==null) throw "Second screw lost its pickup frame";
    var pickup2=materia.assembly.AssemblyFrames.compose(state.worldPose(second.presenter),scaled(pick2));
    var pickAxis=materia.assembly.AssemblyFrames.transformVector(pickup2,0,0,1);
    var approach2=materia.assembly.AssemblyFrames.compose(pickup2,materia.assembly.AssemblyFrames.identity());
    approach2.x-=pickAxis.x*40;approach2.y-=pickAxis.y*40;approach2.z-=pickAxis.z*40;
    check(robot.solveDriverSocket(approach2),"Second pickup approach must be reachable");
    var atSecond=robot.coordinates();
    check(planner.certify(atWork,atSecond),'Second pickup air travel: ${planner.failure}');
    check(robot.solveDriverSocket(pickup2),"Second actual pickup must be reachable");
    check(planner.certify(atSecond,robot.coordinates(),second.screw),'Second pickup approach: ${planner.failure}');
    var body2=state.worldPose(second.screw);
    planner.carry(second.screw,new Transform3(new Vec3((body2.x+approach2.x-pickup2.x)*0.001,
      (body2.y+approach2.y-pickup2.y)*0.001,(body2.z+approach2.z-pickup2.z)*0.001),
      new Quat(body2.qx,body2.qy,body2.qz,body2.qw)),atSecond);
    var work2=state.worldPose(second.frame),entry2=materia.assembly.AssemblyFrames.compose(work2,scaled(second.entry));
    var axis2=materia.assembly.AssemblyFrames.transformVector(entry2,0,0,1);
    entry2.x-=axis2.x*40;entry2.y-=axis2.y*40;entry2.z-=axis2.z*40;
    check(robot.solveDriverSocket(entry2),"Second actual work approach must be reachable");
    check(planner.certify(atSecond,robot.coordinates(),second.screw),'Second held air path: ${planner.failure}');
    var bad=start.copy();bad[0]=1e6;
    check(!planner.certify(bad,atSecond,second.screw),"A geometrically convenient but out-of-limits path must be refused");
    bad[0]=Math.NaN;check(!planner.certify(bad,atSecond,second.screw),"Nonfinite joint paths must be refused");
    var obstruction=approach2;
    planner.obstacle("new-fixture",box(0.001)[0],point(obstruction.x*0.001,obstruction.y*0.001,obstruction.z*0.001));
    check(!planner.certify(atSecond,atSecond,second.screw),"A new fixture must invalidate clearance even after a held-body snapshot was created");
    check(planner.failure!=null && planner.failure.indexOf("new-fixture")>=0,"Refusal must identify the newly observed obstacle");
    Sys.println("Cabinet actual robot reference, pickup and carried air paths plus obstacle/limit refusals passed.");
  }

  static function metric(p:materia.assembly.AssemblyRecord.AssemblyFrame):Transform3
    return new Transform3(new Vec3(p.x*0.001,p.y*0.001,p.z*0.001),new Quat(p.qx,p.qy,p.qz,p.qw));
  static function scaled(p:materia.assembly.AssemblyRecord.AssemblyFrame):materia.assembly.AssemblyRecord.AssemblyFrame
    return {x:p.x*1000,y:p.y*1000,z:p.z*1000,qx:p.qx,qy:p.qy,qz:p.qz,qw:p.qw};

}
