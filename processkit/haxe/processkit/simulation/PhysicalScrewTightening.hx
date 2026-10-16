package processkit.simulation;

import NativeKitSim;
import haxe.Int64;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import nativekit.sim.SimFrame;
import nativekit.sim.SimPose;
import robotkit.spatial.Transform3;
import robotkit.spatial.Vec3;
import robotkit.spatial.Quat;
import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningObservation;
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningPhase;
import robotkit.tool.ScrewdriverContract;
import processkit.screwdriving.TighteningProgram;
import processkit.screwdriving.ScrewStartBinding;
import processkit.screwdriving.ScrewStartBinding.ScrewStartObservation;
import processkit.screwdriving.ScrewdriverReading;
import processkit.screwdriving.ScrewdriverSensor;

/** Explicit reduced physical-joint inputs; no catalog or process-model defaults. */
typedef PhysicalTighteningSettings = {
  var policy:FasteningPolicy;
  /** Actual supplied screw occurrence, distinct from the design connection. */
  var fastenerId:String;
  var clampedBody:nksim_body;
  /** Coulomb coefficient times effective thread radius, metres. */
  var effectiveFrictionRadiusM:Float;
  var spindleVelocityDampingNmPerRadps:Float;
}

/** Measurements and decisions for the shared simulated tool. Owns no actuator.
 * Relative body motion and head/seat contact come from one physics capture;
 * spindle effort is supplied by its existing execution owner for that tick.
 */
class PhysicalScrewTightening {
  public final settings:PhysicalTighteningSettings;
  public final program:TighteningProgram;
  public final rundownTorqueLimitNm:Float;
  public final connectionId:String;
  public final fastenerId:String;
  public final screw:nksim_body;
  public final member:nksim_body;
  public final clock:String;
  var evidence:FasteningEvidence;
  final nominalPolicy:FasteningPolicy;
  final entryHead:Vec3;
  final seatHead:Vec3;
  final bodyToHead:Transform3;
  final maximumEntryOffsetM:Float;
  var startObservation:Null<ScrewStartObservation>;
  public var reading(default,null):ScrewdriverReading = ScrewdriverSensor.idle();
  public var latest(default,null):Null<FasteningObservation>;
  var latestAcquisition:Null<FasteningAcquisition>;
  var rejectedAcquisition:Null<FasteningAcquisition>;
  public var requestedSpeed(default,null):Float = 0;
  public var unpower(default,null):Bool = false;
  public var phase(get,never):FasteningPhase;
  function get_phase():FasteningPhase return evidence.phase;
  public var failure(get,never):Null<String>;
  function get_failure():Null<String> return evidence.failure;
  final hand:Float;
  final axis:Vec3;
  var origin:Vec3;
  var previous:Transform3;
  var previousTime:Float;
  var angle:Float = 0;
  var previousAdvance:Float = 0;
  var snug:Null<Float>;
  public var started(default,null):Bool = false;

  public function new(settings:PhysicalTighteningSettings,program:TighteningProgram,id:String,
      screw:nksim_body,member:nksim_body,worldAxis:Vec3,hand:Float,clock:String,initial:SimFrame,rundownTorqueLimitNm:Float,
      referenceHead:Transform3,bodyToHead:Transform3,maximumEntryOffsetM:Float) {
    if (settings == null || settings.policy == null ||
        !Math.isFinite(settings.effectiveFrictionRadiusM) || settings.effectiveFrictionRadiusM < 0 ||
        !Math.isFinite(settings.spindleVelocityDampingNmPerRadps) || settings.spindleVelocityDampingNmPerRadps<=0 ||
        program == null || program.settings.targetTorqueSource == null ||
        program.settings.targetTorque != settings.policy.targetTorqueNm ||
        !Math.isFinite(rundownTorqueLimitNm) || rundownTorqueLimitNm<=0 || (hand != 1 && hand != -1))
      throw "Physical tightening needs an authored joint policy, target/source, head-seat body and friction radius";
    if (settings.fastenerId==null || StringTools.trim(settings.fastenerId).length==0 || settings.fastenerId.length>4096)
      throw "Physical tightening needs the actual supplied screw occurrence identity";
    if (settings.clampedBody == screw || settings.clampedBody == member || member == screw)
      throw "Physical tightening needs distinct screw, threaded member and head-seat participants";
    this.settings={fastenerId:settings.fastenerId,policy:settings.policy,clampedBody:settings.clampedBody,effectiveFrictionRadiusM:settings.effectiveFrictionRadiusM,
      spindleVelocityDampingNmPerRadps:settings.spindleVelocityDampingNmPerRadps};
    this.program=new TighteningProgram(program.settings,program.stopAtSeat);
    this.rundownTorqueLimitNm=rundownTorqueLimitNm;this.connectionId=id;this.fastenerId=settings.fastenerId;this.screw=screw;this.member=member;this.hand=hand;this.clock=clock;
    var checkedSeat=initial.bodyState(settings.clampedBody);
    var work=transform(initial.bodyState(member).pose);
    previous=work.inverse().compose(transform(initial.bodyState(screw).pose));
    axis=work.rotation.conjugate().rotate(worldAxis).normalized();
    nominalPolicy=settings.policy;this.bodyToHead=bodyToHead;this.maximumEntryOffsetM=maximumEntryOffsetM;
    entryHead=work.inverse().compose(referenceHead).translation;seatHead=entryHead.add(axis.scale(nominalPolicy.advanceM));
    origin=previous.translation;previousTime=initial.simulationTime();
    evidence=new FasteningEvidence(settings.policy,fastenerId,Actuator,"simulation");
  }
  public function refuse(reason:String):Void {evidence.refuse(reason);requestedSpeed=0;}
  /** Actual receipt is separately read by the owner after this frame capture.
   * `zeroApplied` requires its earlier unpower command AND measured zero effort.
   */
  public function observe(frame:SimFrame,sequence:String,torqueNm:Float,zeroApplied:Bool,
      receipt:Float,start:Bool,vacuum:Bool,strokeMm:Float):Void {
    var alreadyFailed=phase==Failed;
    var time=frame.simulationTime(),dt=time-previousTime;
    if (dt <= 0 || dt>settings.policy.maximumSampleAgeSeconds)
      throw "Physical screw measurements need fresh, continuous physics captures";
    var work=transform(frame.bodyState(member).pose);
    var relative=work.inverse().compose(transform(frame.bodyState(screw).pose));
    var delta=relative.rotation.multiply(previous.rotation.conjugate());
    // Quaternion signs are equivalent; choose the short increment before
    // accumulating the actual screw rotation, independently of the spindle.
    var sign=delta.w < 0 ? -1.0 : 1.0;
    var turn=2*Math.atan2(sign*(delta.x*axis.x+delta.y*axis.y+delta.z*axis.z),sign*delta.w);
    angle+=hand*turn;
    var advance=relative.translation.sub(origin).dot(axis);
    var axialSpeed=(advance-previousAdvance)/dt;
    var starting=!started && start && phase!=Failed;
    if (starting) {origin=relative.translation;advance=0;angle=0;}
    var clamp=0.0,worldAxis=work.rotation.rotate(axis);
    if (!frame.contactWrenchesAvailable()) throw "Physical tightening contact loads unavailable";
    for (i in 0...frame.contactCount()) {
      var contact=frame.contactAt(i);
      if (!contact.active || !((contact.bodyA==screw && contact.bodyB==settings.clampedBody) ||
          (contact.bodyB==screw && contact.bodyA==settings.clampedBody))) continue;
      var wrench=contact.wrenchOn(screw);
      if (wrench==null) throw "Physical tightening head-seat load unavailable";
      clamp-=wrench.forceX*worldAxis.x+wrench.forceY*worldAxis.y+wrench.forceZ*worldAxis.z;
    }
    var observation:FasteningObservation={sourceClock:clock,fastenerId:fastenerId,timeSeconds:time,present:true,driveStopped:zeroApplied,
      angleRad:angle,advanceM:advance,angularSpeedRadps:hand*turn/dt,axialSpeedMps:axialSpeed,
      torqueNm:torqueNm,clampForceN:Math.max(0,clamp)};
    latest=observation;
    var acquired:FasteningAcquisition={domain:"simulation",sequence:sequence,receivedClock:clock,receivedAt:receipt,
      torqueSource:Actuator,observation:observation};
    latestAcquisition=acquired;
    if (starting) {
      var binding:ScrewStartObservation={fastenerId:fastenerId,sourceClock:clock,timeSeconds:time,sequence:sequence,
        axisMember:axis.toArray(),entryHeadMember:entryHead.toArray(),seatHeadMember:seatHead.toArray(),
        startHeadMember:relative.compose(bodyToHead).translation.toArray()};
      settings.policy=ScrewStartBinding.policy(nominalPolicy,maximumEntryOffsetM,binding,acquired);
      startObservation=binding;
      evidence=new FasteningEvidence(settings.policy,fastenerId,Actuator,"simulation");
      started=true;
    }
    previous=relative;previousAdvance=advance;previousTime=time;
    requestedSpeed=0;unpower=false;

    if (started && phase != Complete && phase != Failed) {
      if (!start && phase != Stopping) refuse("Physical tightening interrupted before retained stop");
      else {
        if (clamp>0 && snug==null) snug=angle;
        if ((snug==null && angle>program.settings.maximumRunDownAngle) ||
            (snug!=null && angle-cast(snug,Float)>program.settings.maximumAngle))
          refuse("Physical tightening angle exceeded its authored window");
        if (phase == Stopping && (snug == null || angle-cast(snug,Float)<program.settings.minimumAngle))
          refuse("Physical tightening stopped outside its authored minimum angle");
        evidence.observe(acquired);
      }
    }
    if (!alreadyFailed && phase==Failed && rejectedAcquisition==null)
      rejectedAcquisition=FasteningEvidence.copy(acquired);
    switch phase {
      case Rundown: if (start) requestedSpeed=program.settings.runDownSpeed;
      case Tightening: if (start) requestedSpeed=program.settings.finalSpeed;
      case Stopping, Complete: unpower=true;
      case Failed: unpower=Math.abs(observation.angularSpeedRadps)<=settings.policy.restAngularSpeedRadps;
    }
    reading={torqueNm:Math.abs(torqueNm),angle:Math.max(0,angle),speed:observation.angularSpeedRadps,strokeMm:strokeMm,vacuum:vacuum,
      phase:switch phase {case Rundown:ScrewdriverContract.RUN_DOWN;case Tightening:ScrewdriverContract.FINAL;
        case Stopping:ScrewdriverContract.FINAL;case Complete:ScrewdriverContract.COMPLETE;case Failed:ScrewdriverContract.FINAL;},
      result:phase==Complete ? ScrewdriverContract.OK : phase==Failed ? ScrewdriverContract.NO_START : ScrewdriverContract.NONE};
  }
  /** Separate acquisitions continue after stop acceptance, for withdrawal inspection.
   * They must not be appended to the already terminal stop-acceptance trace.
   */
  public function acquisition():Null<FasteningAcquisition> {
    var current=latestAcquisition;return current==null ? null : FasteningEvidence.copy(current);
  }
  /** First acquisition that caused an observation-based refusal. Subsequent
   * braking/settling measurements must not overwrite the rejecting evidence.
   */
  public function failureAcquisition():Null<FasteningAcquisition> {
    var rejected=rejectedAcquisition;return rejected==null ? null : FasteningEvidence.copy(rejected);
  }
  /** Socket state and tool/screw datums measured in this exact acquisition frame. */
  public function withdrawalAcquisition(frame:SimFrame,toolBody:nksim_body,tipLocal:Array<Float>,toolId:String,
      socketReleased:Bool):FasteningRetentionAcquisition {
    var current=latestAcquisition;
    var sequence=Int64.toStr(frame.stepIndex()),time=frame.simulationTime();
    if (current==null || current.sequence!=sequence || current.observation.timeSeconds!=time)
      throw "Withdrawal tool state must match the screw acquisition frame";
    if (toolId==null || StringTools.trim(toolId).length==0 || tipLocal==null || tipLocal.length!=3)
      throw "Withdrawal needs an identified tool and its qualified local datum";
    for (v in tipLocal) if (!Math.isFinite(v)) throw "Withdrawal tool datum must be finite";
    var work=transform(frame.bodyState(member).pose);
    var head=transform(frame.bodyState(screw).pose).compose(bodyToHead).translation;
    var tip=transform(frame.bodyState(toolBody).pose).transformPoint(Vec3.fromArray(tipLocal));
    var clearance=-tip.sub(head).dot(work.rotation.rotate(axis));
    return {acquisition:FasteningEvidence.copy(current),withdrawal:{sourceClock:clock,timeSeconds:time,sequence:sequence,
      fastenerId:fastenerId,toolId:toolId,socketReleased:socketReleased,clearanceM:clearance}};
  }
  public function startBinding():Null<ScrewStartObservation> {
    var current=startObservation;return current==null ? null : ScrewStartBinding.copy(current);
  }
  public function snapshot():Array<FasteningAcquisition> return evidence.snapshot();
  static function transform(p:SimPose):Transform3
    return new Transform3(new Vec3(p.x,p.y,p.z),new Quat(p.qx,p.qy,p.qz,p.qw));
}
