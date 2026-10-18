import haxe.Int64;
import haxe.io.BytesOutput;
import motionkit.event.EventValue;
import motionkit.event.TimedEvent;
import motionkit.robot.CompiledProgram;
import motionkit.robot.KinematicProgramReplay;
import motionkit.robot.ProgramBlock;
import motionkit.robot.ProgramPlanner;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import nativekit.sim.KinematicSession;
import nativekit.sim.SimulationFidelity;

/** Exact native-polynomial replay, window ownership and explicit host barriers. */
class KinematicReplayTests {
  static var assertions=0;
  static function check(ok:Bool,message:String):Void { assertions++; if (!ok) throw message; }
  static function throws(run:Void->Void,message:String):Void {
    var rejected=false; try run() catch (_:Dynamic) rejected=true; check(rejected,message);
  }
  static function sameFloat(a:Float,b:Float):Bool {
    var left=new BytesOutput(),right=new BytesOutput(); left.writeDouble(a); right.writeDouble(b);
    var x=left.getBytes(),y=right.getBytes();
    for (index in 0...8) if (x.get(index)!=y.get(index)) return false;
    return true;
  }
  static function same(a:Int64,b:Int64):Bool return Int64.compare(a,b)==0;
  static function ns(value:String):Int64 return Int64.parseString(value);

  public static function plan(start:Float,end:Float,id:Int,duration:Int64,?events:Array<TimedEvent>):ExecutionPlan {
    var t=Int64.toFloat(duration)*1e-9,d=end-start;
    var trajectory=Trajectory.fromSegments([{timeFromStartNs:Int64.ofInt(0),durationNs:duration,
      coefficients:[[start,0.0,0.0,10*d/(t*t*t),-15*d/(t*t*t*t),6*d/(t*t*t*t*t)]]}]);
    var limits=new ValidationLimits(1,Int64.ofInt(1),Int64.ofInt(1));
    limits.position(0,-100,100); limits.velocity(0,100); limits.acceleration(0,1000); limits.jerk(0,100000);
    var made=ExecutionPlan.create(trajectory,limits,Int64.ofInt(id),[start],[0],[0],[1e-9],[1e-8],[1e-7],events);
    trajectory.dispose(); return made;
  }

  public static function main():Void { run(); Sys.println('Kinematic replay tests passed ($assertions assertions)'); }
  public static function run():Void {
    var session=new KinematicSession<Int64>(time -> {
      if (same(time,Int64.ofInt(7))) throw "rejected source sample";
      return time;
    });
    var large=ns("1234567891234567");
    check(same(session.seek(large),large) && same(session.simulationTimeNs(),large),"Kinematic clock preserves integer nanoseconds");
    throws(() -> session.seek(Int64.ofInt(7)),"source failure propagates");
    check(same(session.simulationTimeNs(),large),"failed sample leaves clock unchanged");
    check(session.fidelity==SimulationFidelity.Kinematic && !session.modelLayers.dynamics &&
      !session.modelLayers.contacts && !session.modelLayers.driveEffects && !session.modelLayers.testDynamics,
      "Kinematic constructs no dynamics layer");
    session.dispose(); throws(() -> session.seek(Int64.ofInt(0)),"disposed source cannot be used");

    var duration=ns("2500000001"),step=ns("137000003");
    var plans=[plan(0,1,1,duration,[new TimedEvent(Int64.ofInt(0),"output",EventValue.Digital(true)),
      new TimedEvent(ns("123456789"),"output",EventValue.Analog(0.5)),
      new TimedEvent(duration,"output",EventValue.Digital(false))]),plan(1,0,2,duration)];
    var compiled=new CompiledProgram([new ProgramBlock([plans[0]],[4],motionkit.robot.ProgramBarrier.Dwell(0.3)),
      new ProgramBlock([plans[1]],[5],motionkit.robot.ProgramBarrier.WaitInput("ready",motionkit.program.InputPredicate.Equals(EventValue.Digital(true)),1.0))],[]);
    var replay=new KinematicProgramReplay(ProgramPlanner.fromCompiled(compiled,Int64.ofInt(1)),[0]);
    var samples=0,events=0;
    try {
      while (replay.barrier==null || switch replay.barrier {case Dwell(_): true; case _: false;}) {
        var frame=replay.next(step);
        if (frame==null) { if(replay.barrier!=null) break; continue; }
        check(frame.fidelity==SimulationFidelity.Kinematic,"sample records fidelity");
        var id=frame.planId;
        if (id!=null) {
          var index=Int64.toInt(id)-1;
          var expected=plans[index].evaluateNanoseconds(frame.localTimeNs);
          for (values in [[expected.positions,frame.state.positions],[expected.velocities,frame.state.velocities],
              [expected.accelerations,frame.state.accelerations],[expected.jerks,frame.state.jerks]])
            for (joint in 0...values[0].length)
              check(sameFloat(values[0][joint],values[1][joint]),
                "replay state is bit-identical to native plan evaluation");
          for (event in frame.events) { events++; check(same(event.timeNs,frame.localTimeNs),"event emitted at its exact polynomial sample"); }
          if (index==0 && same(frame.localTimeNs,duration)) {
            frame.state.positions[0]=99; frame.state.velocities[0]=123;
          }
        }
        samples++;
        check(samples<1000,"replay makes bounded progress");
      }
      check(events==3,"every timed event is emitted exactly once");
      check(plans[0].isClosed() && plans[1].isClosed(),"consumed native windows are retired");
      var at=Int64.add(Int64.add(duration,duration),ns("300000000"));
      check(same(replay.simulationTimeNs(),at),"whole clock is exact window durations plus dwell");
      check(replay.provideInput("ready",EventValue.Digital(false),ns("100000000"))==null,"mismatched input cannot open barrier");
      check(same(replay.simulationTimeNs(),at),"unresolved input does not fabricate elapsed time");
      throws(() -> replay.provideInput("ready",EventValue.Digital(true),ns("1000000001")),"input timeout is enforced");
      var held=replay.provideInput("ready",EventValue.Digital(true),ns("123456789"));
      check(held!=null && same(held.elapsedNs,ns("123456789")) && held.state.velocities[0]==0,"explicit observation emits elapsed held geometry");
      check(replay.next(step)==null && replay.completed,"replay completes after the input barrier");
    } catch (error:Dynamic) { replay.dispose(); throw error; }
    replay.dispose();

    var jump=plan(2,3,1,duration);
    var invalid=new KinematicProgramReplay(ProgramPlanner.fromCompiled(
      new CompiledProgram([new ProgramBlock([jump],[0],null)],[]),Int64.ofInt(1)),[0]);
    throws(() -> invalid.next(step),"replay cannot hide a bad start admission");
    check(same(invalid.simulationTimeNs(),Int64.ofInt(0)),"rejected plan does not advance clock");
    invalid.dispose(); check(jump.isClosed(),"failed replay releases native coefficients");
  }
}
