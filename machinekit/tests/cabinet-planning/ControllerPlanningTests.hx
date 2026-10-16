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

}
