import haxe.Int64;
import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import machinekit.assembly.AssemblyRecipe.AssemblyEvidence;
import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningPolicy.FasteningConfig;
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import robotkit.manipulation.FasteningRetentionEvidence;
import robotkit.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;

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
  static function drive():FasteningEvidence {
    var result=new FasteningEvidence(new FasteningPolicy(config()),"screw",Actuator,"simulation");
    for (i in 0...100) {
      result.observe({domain:"simulation",sequence:Int64.toStr(Int64.parseString("9007199254740993")+Int64.ofInt(i)),
        receivedClock:"fixture",receivedAt:i*0.005,torqueSource:Actuator,observation:{sourceClock:"fixture",timeSeconds:i*0.005,
          fastenerId:"screw",present:true,driveStopped:i>=30,angleRad:i==0 ? 0 : 2*Math.PI,advanceM:i==0 ? 0 : 0.001,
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
    var args=Sys.args(),path=args.length==0 ? "build/evaluation.json" : args[0];
    sys.FileSystem.createDirectory(haxe.io.Path.directory(path));
    sys.io.File.saveContent(path,haxe.Json.stringify({version:1,scope:"synthetic recipe-boundary checks; no executed assembly",boundRecipeJson:run.recipe.encode(),boundRecipe:haxe.Json.parse(run.recipe.encode()),assemblyRun:decoded},null,"\t")+"\n");
    Sys.println("Assembly recipe: explicit fastening scope, continuous withdrawal replay, atomic refusal, bound policies, detached persistence and rework passed.");
  }
}
