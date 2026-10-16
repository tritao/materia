import haxe.Int64;
import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import machinekit.assembly.AssemblyRecipe.AssemblyEvidence;
import machinekit.assembly.AssemblyFasteningCapture;
import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningPolicy.FasteningConfig;
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningRetentionEvidence;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import processkit.screwdriving.ScrewStartBinding;
import processkit.screwdriving.ScrewStartBinding.ScrewStartObservation;

/** Synthetic recipe-boundary evidence; no executed product assembly is claimed. */
class AssemblyRecipeTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function rejects(action:Void->Void):Void {
    var refused=false;try action() catch (_:Dynamic) refused=true;
    check(refused,"An incomplete or mismatched installed fastening was recorded");
  }
  static function config():FasteningConfig return {
    pitchM:0.001,advanceM:0.001,depthToleranceM:0.0001,leadToleranceM:0.0001,
    driveSpeedRadps:2,targetTorqueNm:0.1,torqueToleranceNm:0.01,maximumTorqueNm:0.2,
    maximumRundownTorqueNm:0.05,minimumClampN:5,maximumClampN:100,stableSeconds:0.1,
    timeoutSeconds:10,maximumSampleAgeSeconds:0.02,restAngularSpeedRadps:0.01,
    restAxialSpeedMps:0.00001,reverseToleranceRad:0.1
  };
  static function recipe(scope:String="installed"):AssemblyRecipe return new AssemblyRecipe({
    version:AssemblyRecipe.VERSION,product:"synthetic-withdrawal-boundary",lengthUnit:"mm",parts:["screw"],tools:["driver"],connections:[],
    operations:[{id:"install",label:"Reference screw",skill:"screwdrive",executor:"robot",requires:[],parts:["screw"],tools:["driver"],
      recovery:"Stop and inspect",checks:[{id:"secured",kind:"fastener",subject:"screw",fasteningScope:scope,
        fasteningPolicy:config(),fasteningTorqueSource:Actuator,
        fasteningRetention:scope=="installed" ? {toolId:"driver",minimumClearanceM:0.02} : null}]},
      {id:"inspect",label:"Reference inspection",skill:"inspect",executor:"test-station",requires:["install"],parts:["screw"],tools:[],
        recovery:"Rework installation",checks:[{id:"checked",kind:"inspection",subject:"screw"}]}]});
  static function drive(advanceM:Float=0.001):FasteningEvidence {
    var result=new FasteningEvidence(new FasteningPolicy(config()).withAdvanceM(advanceM),"screw",Actuator,"simulation");
    for (i in 0...100) {
      result.observe({domain:"simulation",sequence:Int64.toStr(Int64.parseString("9007199254740993")+Int64.ofInt(i)),
        receivedClock:"fixture",receivedAt:i*0.005,torqueSource:Actuator,observation:{sourceClock:"fixture",timeSeconds:i*0.005,
          fastenerId:"screw",present:true,driveStopped:i>=30,angleRad:i==0 ? 0 : 2*Math.PI*advanceM/0.001,advanceM:i==0 ? 0 : advanceM,
          angularSpeedRadps:0,axialSpeedMps:0,torqueNm:i<30 ? 0.1 : 0,clampForceN:i==0 ? 0 : 20}});
      if (result.phase==Complete) return result;
    }
    throw "Synthetic fixture failed to establish drive-stop acceptance";
  }
  static function withdrawal(base:FasteningEvidence):Array<FasteningRetentionAcquisition> {
    var gate=new FasteningRetentionEvidence(base,"driver",0.02),samples=base.snapshot(),last=samples[samples.length-1];
    for (i in 1...100) {
      var a=FasteningEvidence.copy(last);a.sequence=Int64.toStr(Int64.parseString(last.sequence)+Int64.ofInt(i));
      a.observation.timeSeconds+=i*0.005;a.receivedAt=a.observation.timeSeconds;
      gate.observe({acquisition:a,withdrawal:{sourceClock:"fixture",timeSeconds:a.observation.timeSeconds,sequence:a.sequence,
        fastenerId:"screw",toolId:"driver",socketReleased:true,clearanceM:0.021}});
      if (gate.phase==Complete) return gate.snapshot();
    }
    throw "Synthetic fixture failed to establish withdrawal acceptance";
  }
  public static function main():Void {
    PlanningRecipeTests.run();
    var qualified=new FasteningPolicy(config()),exported=qualified.configuration();
    exported.maximumClampN=999;
    check(qualified.maximumClampN==100 && qualified.withAdvanceM(0.0012).maximumClampN==100,
      "Exporting or rebinding travel must preserve the immutable authored force limit");
    var base=drive(),driveTrace=base.snapshot(),withdrawalTrace=withdrawal(base);
    function record():Array<AssemblyEvidence> return [{checkId:"secured",passed:true,
      fasteningAcquisitions:[for (s in driveTrace) FasteningEvidence.copy(s)],
      fasteningRetentionAcquisitions:[for (s in withdrawalTrace) FasteningRetentionEvidence.copy(s)]}];
    var authoring=recipe(),run=new AssemblyRun(authoring,"simulation"),hash=run.recipeSha256;
    authoring.operation("install").checks[0].fasteningRetention.minimumClearanceM=100;
    rejects(() -> {new AssemblyRun(authoring,"simulation").complete("install","simulation",record());});
    rejects(() -> {run.complete("install","simulation",[{checkId:"secured",passed:true}]);});
    rejects(() -> {run.complete("install","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:driveTrace}]);});
    for (fault in ["truncated","tool","clock","release","sequence","domain","check"]) {
      var e=record(),r=e[0].fasteningRetentionAcquisitions;
      if (r==null) throw "Synthetic fixture lost its withdrawal trace";
      switch fault {
        case "truncated": r.pop();
        case "tool": r[0].withdrawal.toolId="other";
        case "clock": r[0].withdrawal.sourceClock="other";
        case "release": for (s in r) s.withdrawal.socketReleased=false;
        case "sequence": r[0].acquisition.sequence=driveTrace[driveTrace.length-1].sequence;
        case "domain": r[0].acquisition.domain="physical";
        case "check": e[0].checkId="other";
      }
      rejects(() -> {run.complete("install","simulation",e);});
      check(run.completed().length==0,'Refused $fault evidence must leave the whole operation pending');
    }
    var evidence=record();run.complete("install","simulation",evidence);
    evidence[0].fasteningRetentionAcquisitions[0].withdrawal.clearanceM=999;
    run.complete("inspect","simulation",[{checkId:"checked",passed:true}]);
    var report=run.report(),decoded:Dynamic=haxe.Json.parse(report);
    var records:Array<Dynamic> = Reflect.field(decoded,"evidence");
    var checks:Array<Dynamic> = Reflect.field(records[0],"checks");
    var retained:Array<Dynamic> = Reflect.field(checks[0],"fasteningRetentionAcquisitions");
    check(Reflect.field(decoded,"version")==AssemblyRun.REPORT_VERSION && run.finished() && run.recipeSha256==hash,
      "Installed recipe completion must preserve its bound qualification and versioned evidence");
    check(Reflect.field(Reflect.field(retained[0],"withdrawal"),"clearanceM")==0.021 &&
      Reflect.field(Reflect.field(retained[0],"acquisition"),"sequence")==withdrawalTrace[0].acquisition.sequence,
      "Assembly reports must detach withdrawal measurements and preserve decimal 64-bit sequences");
    var missing=recipe();missing.operation("install").checks[0].fasteningRetention=null;
    rejects(() -> {new AssemblyRun(missing,"simulation").complete("install","simulation",record());});
    var invalid=recipe();invalid.operation("install").checks[0].fasteningScope="drive-stop";
    rejects(() -> {new AssemblyRecipe(invalid.data);});
    invalid=recipe();invalid.operation("install").checks[0].fasteningScope=null;
    rejects(() -> {new AssemblyRecipe(invalid.data);});
    var reference=new AssemblyRun(recipe("drive-stop"),"simulation");
    rejects(() -> {reference.complete("install","simulation",record());});
    reference.complete("install","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:driveTrace}]);
    check(run.invalidate("install").length==2 && !run.finished(),"Installed fastening rework must invalidate downstream inspection");
    var measuredStart=measuredStartChecks(),capture=captureChecks();
    var args=Sys.args(),path=args.length==0 ? "build/evaluation.json" : args[0];
    sys.FileSystem.createDirectory(haxe.io.Path.directory(path));
    sys.io.File.saveContent(path,haxe.Json.stringify({version:2,scope:"synthetic recipe-boundary checks; no executed assembly",boundRecipeJson:run.recipe.encode(),boundRecipe:haxe.Json.parse(run.recipe.encode()),assemblyRun:decoded,
      measuredStart:measuredStart,capture:capture},null,"\t")+"\n");
    Sys.println("Assembly recipe: explicit fastening scope, measured-start binding, continuous withdrawal replay, atomic refusal, bound policies, detached persistence and rework passed.");
  }

  static function measuredStartChecks():Dynamic {
    var acquired=drive(0.0012),trace=acquired.snapshot(),first=trace[0],retained=withdrawal(acquired);
    var start:ScrewStartObservation = {fastenerId:"screw",sourceClock:first.observation.sourceClock,
      timeSeconds:first.observation.timeSeconds,sequence:first.sequence,
      axisMember:[0,0,1],entryHeadMember:[0,0,0],seatHeadMember:[0,0,0.001],startHeadMember:[0,0,-0.0002]};
    function record():Array<AssemblyEvidence> return [{checkId:"secured",passed:true,fasteningStart:ScrewStartBinding.copy(start),
      fasteningAcquisitions:[for (a in trace) FasteningEvidence.copy(a)],
      fasteningRetentionAcquisitions:[for (a in retained) FasteningRetentionEvidence.copy(a)]}];
    var authoring=recipe();authoring.operation("install").checks[0].fasteningLeadInM=0.0003;
    var decoded=AssemblyRecipe.decode(authoring.encode());
    check(decoded.operation("install").checks[0].fasteningLeadInM==0.0003,"Measured-start lead-in must survive recipe serialization");
    var run=new AssemblyRun(decoded,"simulation");
    var liveRun=new AssemblyRun(decoded,"simulation"),live=new AssemblyFasteningCapture(liveRun,"install","secured");
    for (i in 0...trace.length) {
      var a=trace[i];
      live.observe({acquisition:a,withdrawal:{sourceClock:a.observation.sourceClock,timeSeconds:a.observation.timeSeconds,
        sequence:a.sequence,fastenerId:"screw",toolId:"driver",socketReleased:false,clearanceM:0}},i==0 ? start : null);
    }
    for (a in retained) live.observe(a);
    live.complete();
    check(liveRun.completed().length==1,"Live measured-start capture and persisted replay must accept the same travel");
    for (fault in ["missing","clock","sequence","time","identity","outside","radial","seat","axis","first"]) {
      var records=record(),r=records[0],s=r.fasteningStart;
      if (s==null) throw "Synthetic measured start unavailable";
      switch fault {
        case "missing": r.fasteningStart=null;
        case "clock": s.sourceClock="other";
        case "sequence": s.sequence="1";
        case "time": s.timeSeconds=0.001;
        case "identity": s.fastenerId="other";
        case "outside": s.startHeadMember[2]=-0.0004;
        case "radial": s.startHeadMember[0]=0.0004;
        case "seat": s.seatHeadMember[2]=0.0012;
        case "axis": s.axisMember[2]=2;
        case "first": r.fasteningAcquisitions.shift();
      }
      rejects(() -> run.complete("install","simulation",records));
      check(run.completed().length==0,'Refused measured start $fault must leave operation pending');
    }
    rejects(() -> new AssemblyRun(recipe(),"simulation").complete("install","simulation",record()));
    var valid=record();run.complete("install","simulation",valid);
    var savedStart=valid[0].fasteningStart;
    if (savedStart==null) throw "Synthetic measured start unavailable";
    savedStart.startHeadMember[2]=100;
    var report:Dynamic=haxe.Json.parse(run.report());
    var evidence:Array<Dynamic> = Reflect.field(report,"evidence"),checks:Array<Dynamic> = Reflect.field(evidence[0],"checks");
    var saved=Reflect.field(checks[0],"fasteningStart"),head:Array<Dynamic> = Reflect.field(saved,"startHeadMember");
    check(head[2]==-0.0002,"Run must detach saved measured-start geometry");
    for (lead in [0.0,-1.0,Math.NaN,Math.POSITIVE_INFINITY]) {
      var invalid=recipe();invalid.operation("install").checks[0].fasteningLeadInM=lead;
      rejects(() -> new AssemblyRecipe(invalid.data));
    }
    var missingPolicy=recipe();missingPolicy.operation("install").checks[0].fasteningLeadInM=0.0003;
    missingPolicy.operation("install").checks[0].fasteningPolicy=null;
    missingPolicy.operation("install").checks[0].fasteningTorqueSource=null;
    rejects(() -> new AssemblyRecipe(missingPolicy.data));
    return {recipeJson:liveRun.recipe.encode(),assemblyRun:haxe.Json.parse(liveRun.report())};
  }

  static function captureChecks():Dynamic {
    var accepted=drive(),trace=accepted.snapshot(),withdrawn=withdrawal(accepted);
    function paired(a:FasteningAcquisition):FasteningRetentionAcquisition return {acquisition:FasteningEvidence.copy(a),
      withdrawal:{sourceClock:a.observation.sourceClock,timeSeconds:a.observation.timeSeconds,sequence:a.sequence,
        fastenerId:"screw",toolId:"driver",socketReleased:false,clearanceM:0}};
    var authoring=recipe();authoring.operation("install").checks.push({id:"inspected",kind:"inspection",subject:"screw"});
    var run=new AssemblyRun(authoring,"simulation"),capture=new AssemblyFasteningCapture(run,"install","secured");
    rejects(() -> new AssemblyFasteningCapture(run,"inspect","checked"));
    rejects(() -> new AssemblyFasteningCapture(new AssemblyRun(recipe(),"walkthrough"),"install","secured"));
    rejects(() -> capture.complete());
    for (a in trace) capture.observe(paired(a));
    check(capture.phase==Stopping,"Installed capture must continue after accepted drive stop");
    rejects(() -> capture.evidence());
    for (a in withdrawn) capture.observe(a);
    check(capture.phase==Complete && run.completed().length==0,"Accepted passive capture must not record an operation automatically");
    var copy=capture.evidence(),copied=copy.fasteningAcquisitions;
    if (copied==null) throw "Capture lost accepted drive evidence";
    copied[0].sequence="1";
    check(capture.driveAcquisitions()[0].sequence==trace[0].sequence,"Capture must detach evidence views");
    rejects(() -> capture.complete());
    check(run.completed().length==0,"Missing sibling check must leave the entire operation pending");
    capture.complete([{checkId:"inspected",passed:true}]);
    var acceptedReport=run.report();
    rejects(() -> new AssemblyFasteningCapture(run,"install","secured"));
    run.invalidate("install");
    check(capture.phase==Failed,"Rework must invalidate previously accepted live captures");
    rejects(() -> capture.complete([{checkId:"inspected",passed:true}]));

    for (fault in ["duplicate","domain","load","gap","withdrawal","missing-withdrawal","missing","observation","rework"]) {
      var candidateRun=new AssemblyRun(recipe(),"simulation"),candidate=new AssemblyFasteningCapture(candidateRun,"install","secured");
      var first=paired(trace[0]);
      if (fault=="domain") first.acquisition.domain="physical";
      candidate.observe(first);
      switch fault {
        case "duplicate": candidate.observe(first);
        case "domain": {}
        case "load":
          var next=paired(trace[1]);next.acquisition.observation.clampForceN=101;candidate.observe(next);
        case "gap": candidate.observe(paired(trace[10]));
        case "withdrawal":
          for (i in 1...trace.length) candidate.observe(paired(trace[i]));
          var next=FasteningRetentionEvidence.copy(withdrawn[0]);next.withdrawal.toolId="other";candidate.observe(next);
          var rejected=candidate.rejectedWithdrawalAcquisition();
          check(rejected!=null && rejected.withdrawal.toolId=="other","Capture must preserve the rejecting withdrawal frame");
        case "missing-withdrawal":
          for (i in 1...trace.length) candidate.observe(paired(trace[i]));
          candidate.observe({acquisition:withdrawn[0].acquisition,withdrawal:null});
        case "missing": candidate.observe(null);
        case "observation":
          var next=paired(trace[1]);next.acquisition.observation=null;candidate.observe(next);
        case "rework": candidateRun.invalidate("install");candidate.observe(paired(trace[1]));
      }
      check(candidate.phase==Failed && candidateRun.completed().length==0,'Live capture must refuse $fault');
      var reason=candidate.failure;candidate.observe(paired(trace[trace.length-1]));
      check(candidate.failure==reason,"Later braking observations must not replace the first capture refusal");
      rejects(() -> candidate.complete());
    }
    return {recipeJson:run.recipe.encode(),assemblyRun:haxe.Json.parse(acceptedReport),reworkGeneration:run.generation};
  }
}
