import processkit.simulation.JointScrewdrivingMotion;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;

class JointMotionTests {
  static function target(x:Float,y:Float):Transform3 return new Transform3(new Vec3(x,y,0),Quat.identity());
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  public static function run():Void {
    var q=[0.0,0.0],certificates=0,writes=0;
    var motion=new JointScrewdrivingMotion(() -> q,(sample,_) -> {
      writes++;q=sample.copy();sample[0]=1000;
    },pose -> [pose.translation.x,pose.translation.y],(first,last,contact) -> {
      if (contact || last[0]>3) throw "Unqualified joint edge";
      certificates++;first[0]=1000;last[0]=1000;
    },[1,1]);
    motion.move(target(1,2),false);motion.update(1);
    check(q[0]==0.5 && q[1]==1 && certificates==1 && writes==1,
      "Playback must preserve the exact certified joint interpolation and each joint's speed bound");
    motion.update(1);
    check(motion.completed() && q[0]==1 && q[1]==2 && certificates==1,
      "Playback must reach its certified endpoint without per-tick IK or recertification");
    var refused=false;try motion.move(target(4,0),false) catch (_:Dynamic) refused=true;
    check(refused && q[0]==1 && q[1]==2,"A refused edge cannot move its joint owner");
    refused=false;try motion.move(target(Math.NaN,0),false) catch (_:Dynamic) refused=true;
    check(refused && q[0]==1,"Nonfinite IK endpoints must be refused before certification");
    motion.move(target(0,0),false);motion.update(0.2);motion.stop();
    var stopped=q.copy();motion.update(1);
    check(motion.stopped() && q[0]==stopped[0] && q[1]==stopped[1],"Planning stop must preserve its accepted joint sample");
    motion.move(target(0,0),false);q[0]+=0.01;var committed=writes;motion.update(0.1);
    check(motion.failure()!=null && !motion.stopped() && writes==committed,
      "An external state change must invalidate the certified curve before another sample is written");
    var ignored=new JointScrewdrivingMotion(() -> [0.0],(_,_) -> {},_ -> [1.0],(_,_,_) -> {},[1]);
    ignored.move(target(1,0),false);ignored.update(1);
    check(ignored.failure()!=null && !ignored.completed(),"An uncommitted joint sample cannot be reported as successful playback");
    var smoothQ=[0.0],velocity=0.0,peakSpeed=0.0,peakAcceleration=0.0,seconds=0.0;
    var smooth=new JointScrewdrivingMotion(() -> smoothQ,(next,dt) -> {
      var speed=(next[0]-smoothQ[0])/dt;
      peakSpeed=Math.max(peakSpeed,Math.abs(speed));
      peakAcceleration=Math.max(peakAcceleration,Math.abs(speed-velocity)/dt);
      velocity=speed;smoothQ=next;seconds+=dt;
    },_ -> [1.0],(_,_,_) -> {},[1],0.1,[0.5]);
    smooth.move(target(1,0),false);
    for (_ in 0...10000) {if (smooth.completed()) break;smooth.update(0.01);}
    check(smooth.completed() && smoothQ[0]==1 && seconds>3 && peakSpeed<=1 && peakAcceleration<=0.500001,
      "Smooth joint playback must preserve the same edge while bounding speed and acceleration from rest to rest");
  }
}
