import haxe.Int64;
import nativekit.scene.Scene;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneView;
import nativekit.scene.GeometryData;
import nativekit.scene.MaterialData;
import nativekit.scene.Transform;
import robotkit.model.RobotModel;
import robotkit.model.Link;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.JointLimits;
import robotkit.model.Frame;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.SimulationHarness;
import robotkit.simulation.SimulatedRobot;
import robotkit.manipulation.Manipulator;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;
import robotkit.spatial.Transform3;
import motionkit.robot.ServoSession;
import motionkit.robot.ServoPlan.ServoPlanOptions;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessTimedEvent;
import sensorkit.LaserCalibration;
import sensorkit.LaserProfile.LaserPoint;
import sensorkit.LaserProfile;
import sensorkit.render.SceneLaserProfiler;
import sensorkit.render.SceneLaserSource;
import processkit.perception.LaserSeamTracker;
import processkit.perception.LaserSeamTracker.LaserProfileCapture;
import processkit.WeldTrackingMotion;
import processkit.WeldTrackingMotion.WeldTrackingTick;

/** Executed observed-motion check; real welding process/deposition is checked by the application gates. */
class WeldTrackingGpuTests {
  static function check(value:Bool,message:String):Void {if(!value)throw message;}
  public static function run(gpu:haxeon.gpu.Renderer):Void {
    var renderer=SceneRenderer.create(gpu.nativeHandle()),scene=Scene.create();
    var geometry=scene.createGeometry(),mesh=new GeometryData();
    for(y in [-0.1,0.001,0.1])for(z in [-0.1,0.1])mesh.addVertex(0.202+Math.abs(y-0.001),y,z);
    mesh.addTriangle(0,2,3);mesh.addTriangle(0,3,1);mesh.addTriangle(2,4,5);mesh.addTriangle(2,5,3);
    mesh.setBounds(0.202,-0.1,-0.1,0.303,0.1,0.1);scene.setGeometryData(geometry,mesh);
    var material=scene.createMaterial();scene.setMaterialData(material,MaterialData.opaque(0.5,0.5,0.5));
    var transaction=scene.beginTransaction(),node=transaction.createNode();
    transaction.setGeometry(node,geometry);transaction.setMaterial(node,material);transaction.commit();
    var snapshot=scene.snapshot();
    var model=new RobotModel("Observed Cartesian fixture"),base=model.addLink(new Link("base")),parent=base;
    var axes=[[1.0,0.0,0.0],[0.0,1.0,0.0],[0.0,0.0,1.0]];
    for(i in 0...3) {
      var child=model.addLink(new Link('axis$i'));
      var joint=new Joint('q$i',JointType.Prismatic,parent,child);
      joint.axis=axes[i];joint.limits=new JointLimits(-0.1,0.1,0.1,100,1.0);
      if(i==0)joint.parentFramePosition=[0.2,0,0];
      model.addJoint(joint);parent=child;
    }
    model.addFrame(new Frame("tcp",parent));
    var blueprint=RobotRuntimeCompiler.compile(model,new robotkit.profile.RobotProfile());
    blueprint.addChannel(new ProcessChannelDeclaration("fixture.arc",ProcessEventValue.Digital(false)));
    var harness=new SimulationHarness(0.01),runtime=harness.simulation.addRobot(blueprint),tick=0;
    for(_ in 0...20)harness.step(Int64.ofInt(++tick));
    var robot=new SimulatedRobot("observed",runtime,model.name,[for(link in model.links)link.id],[for(joint in model.joints)joint.id]);
    var arm=new Manipulator(model,base.id,"tcp");
    var servo=new ServoSession(robot,arm,0.01,1e-3,1e-4,
      new ServoPlanOptions(Int64.ofInt(blueprint.revision),Int64.ofInt(blueprint.calibrationRevision),0.02));
    function box(z0:Float,z1:Float,size:Float):Array<Float> {
      var vertices:Array<Float> = [];
      for(x in [-size,size])for(y in [-size,size])for(z in [z0,z1]) {
        vertices.push(x);vertices.push(y);vertices.push(z);
      }
      return vertices;
    }
    var clearance=new robotkit.collision.CollisionClearance(arm,[
      {name:"head",link:parent.id,vertices:box(-0.001,0.001,0.001),tool:false},
      {name:"wall",link:base.id,vertices:box(0.020,0.021,1.0),tool:false}
    ],[0.0,0.0,0.0],()->new collisionkit.native.NativeCollisionWorld(),0.003,0.0005);
    servo.clearance=clearance;
    var calibration=new LaserCalibration(128,64,0.4,0.01,1,new LaserPoint(0,0,1),0,new LaserPoint(0,-1,0),0.01);
    var clock=robot.snapshot().sourceClockId;
    var source=new SceneLaserSource<Transform3>(new SceneLaserProfiler(calibration,1),"camera",clock,50,0.02);
    var latest:Null<LaserProfileCapture> = null;
    var available=true;
    var owner=new WeldTrackingMotion(servo,new LaserSeamTracker("camera","base",clock,0.1),() -> available ? latest : null);
    var tangent=new Vec3(0,0,1),a=new Vec3(1,-1,0),b=new Vec3(1,1,0);
    function pose():Transform3 return arm.tcpPose([for(i in 0...3)robot.snapshot().positions.get(i)]);
    function advance(z:Float,feed:Float,allowClearanceFailure:Bool=false):Null<WeldTrackingTick> {
      var now=Int64.toFloat(robot.snapshot().sourceTimestampNs)*1e-9;
      if(source.captureDue(now)) {
        var camera=new Transform3(pose().translation.add(new Vec3(-0.2,0,0)),Quat.identity());
        var p=camera.translation;
        source.capture(now,renderer,snapshot,Transform.identity().translated(p.x,p.y,p.z),new SceneView(),camera);
      }
      for(packet in source.deliver(now)) {
        var points=packet.profile.points;
        var noisy=[for(i in 0...points.length)new LaserPoint(points[i].x+0.00002*Math.sin(i*3.7),points[i].y,points[i].z)];
        var profile=new LaserProfile(packet.profile.frame,packet.profile.sequence,packet.profile.captureTime,
          packet.profile.deliveryTime,packet.profile.clock,noisy);
        latest=new LaserProfileCapture(profile,calibration,packet.context,"base",profile.captureTime,clock);
      }
      var result=owner.update(new Transform3(new Vec3(0.2,0,z),Quat.identity()),tangent,a,b,new Vec3(0,0,feed),Vec3.zero());
      harness.step(Int64.ofInt(++tick));
      check(owner.failure==null || allowClearanceFailure,'Observed motion failed: ${owner.failure}');
      return result;
    }
    var recoveryState=owner.processMotionState();
    check(recoveryState.readyForRecovery(),"Unacquired observed-rest owner allows process recovery");
    owner.start();
    check(!recoveryState.readyForRecovery(),"Acquired owner blocks recovery even before its first motion");
    var aligned=false;
    for(_ in 0...300) {
      var result=advance(0,0);
      if(result!=null && result.atTarget) {aligned=true;break;}
    }
    check(aligned && pose().translation.sub(new Vec3(0.202,0.001,0)).norm()<0.0001,
      "Executed pre-alignment must reach the measured rendered corner");
    var alignmentError=pose().translation.sub(new Vec3(0.202,0.001,0)).norm();
    servo.queueEvents([new ProcessTimedEvent(Int64.ofInt(0),"fixture.arc",ProcessEventValue.Digital(true))]);
    var progress=0.0;
    for(i in 0...200) {
      if(i==60) {
        var moved=scene.beginTransaction();moved.setTransform(node,Transform.identity().translated(0.001,0,0));moved.commit();
        snapshot.dispose();snapshot=scene.snapshot();
      }
      progress+=0.005*0.01;advance(progress,0.005);
    }
    check(Math.abs(pose().translation.x-0.203)<0.0001 && Math.abs(pose().translation.y-0.001)<0.0001,
      "Live executed motion must follow the rendered displacement");
    check(Math.abs(pose().translation.z-progress)<0.0001,"Measured correction must preserve authored along-seam progress");
    var trackingError=pose().translation.sub(new Vec3(0.203,0.001,progress)).norm();
    check(switch runtime.channelValue("fixture.arc") {case Digital(value):value;case _:false;},"Outputs must execute in the tracking owner's stream");
    available=false;
    owner.update(new Transform3(new Vec3(0.2,0,progress),Quat.identity()),tangent,a,b,new Vec3(0,0,0.005),Vec3.zero());
    check(owner.failure!=null,"Missing observation must fail active tracking");
    harness.step(Int64.ofInt(++tick));
    check(switch runtime.channelValue("fixture.arc") {case Digital(value):!value;case _:false;},"Tracking failure must safe arc output on the first native control cycle");
    for(_ in 0...100)harness.step(Int64.ofInt(++tick));
    check(owner.atRest(),"Native abort must brake the tracking owner to observed rest");
    check(recoveryState.readyForRecovery(),"Native abort and observed rest release shared process recovery");
    available=true;owner.start();
    var reacquired=false;
    for(_ in 0...50)if(advance(progress,0)!=null) {reacquired=true;break;}
    check(reacquired,"A new motion acquisition must receive a capture from its own epoch");
    servo.queueEvents([new ProcessTimedEvent(Int64.ofInt(0),"fixture.arc",ProcessEventValue.Digital(true))]);
    for(_ in 0...10)advance(progress,0);
    check(switch runtime.channelValue("fixture.arc") {case Digital(value):value;case _:false;},"Stale-data trial must begin with an executed arc output");
    // Keep returning the same delivered packet while control commands remain live.
    for(_ in 0...30) {
      if(owner.failure!=null)break;
      owner.update(new Transform3(new Vec3(0.2,0,progress),Quat.identity()),tangent,a,b,Vec3.zero(),Vec3.zero());
      harness.step(Int64.ofInt(++tick));
    }
    check(owner.failure!=null && owner.failure.indexOf("Stale")>=0,"Repeated polling must cause an executed stale-observation stop");
    check(switch runtime.channelValue("fixture.arc") {case Digital(value):!value;case _:false;},"Stale observation must safe arc on the first native control cycle");
    for(_ in 0...100)harness.step(Int64.ofInt(++tick));
    check(owner.atRest(),"Stale-observation abort must reach observed rest");
    owner.start();
    for(_ in 0...50)if(advance(progress,0)!=null)break;
    servo.queueEvents([new ProcessTimedEvent(Int64.ofInt(0),"fixture.arc",ProcessEventValue.Digital(true))]);
    var minimumGap=1.0;
    for(_ in 0...500) {
      progress+=0.005*0.01;
      advance(progress,0.005,true);
      minimumGap=Math.min(minimumGap,0.020-(pose().translation.z+0.001));
      if(owner.failure!=null)break;
    }
    check(owner.failure!=null && owner.failure.indexOf("Servo clearance")>=0,
      "Continuous servo clearance must reject motion toward the wall");
    check(switch runtime.channelValue("fixture.arc") {case Digital(value):!value;case _:false;},
      "Clearance rejection must safe arc on the first native control cycle");
    for(_ in 0...100) {
      harness.step(Int64.ofInt(++tick));
      minimumGap=Math.min(minimumGap,0.020-(pose().translation.z+0.001));
    }
    check(owner.atRest(),"Clearance rejection must reach observed rest");
    check(minimumGap>=0.003-0.000001,'Native braking must preserve the three millimetre clearance margin: ${minimumGap*1000} mm');
    Sys.println('Continuous servo clearance: minimum gap ${minimumGap*1000} mm; arc-off/rest passed');
    Sys.println('Rendered observed motion: alignment ${alignmentError*1000} mm, live displacement tracking ${trackingError*1000} mm with 20 micrometre noise; missing/stale arc-off/rest passed');
    servo.dispose();harness.dispose();snapshot.dispose();renderer.dispose();scene.dispose();
  }
}
