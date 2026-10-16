import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import machinekit.assembly.AssemblyRecipe.AssemblyEvidence;
import machinekit.assembly.PlanningFasteningEvidence;
import machinekit.assembly.PlanningFasteningEvidence.PlanningFasteningReceipt;
import materia.project.SceneScrewDefinition.TighteningSettings;
import processkit.screwdriving.TighteningModel;
import processkit.screwdriving.TighteningProgram;
import processkit.simulation.ClockedTighteningProcess;
import robotkit.tool.ScrewdriverContract;

/** Synthetic recipe boundary driven by the actual shared process model. */
class PlanningRecipeTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function refuses(action:Void->Void):Void {
    var failed=false;try action() catch (_:Dynamic) failed=true;
    check(failed,"Invalid planning result must refuse atomically");
  }
  static function program():TighteningSettings return {targetTorqueSource:"synthetic planning fixture",
    runDownSpeed:2,finalSpeed:0.5,targetTorque:0.1,minimumAngle:0.05,maximumAngle:0.3,
    runDownTorqueLimit:0.05,finalTorqueLimit:0.2,maximumRunDownAngle:10,minimumStroke:0.5,maximumStroke:2};
  static function recipe():AssemblyRecipe return new AssemblyRecipe({version:AssemblyRecipe.VERSION,
    product:"planning-reference",lengthUnit:"mm",parts:["screw","support"],tools:["driver"],connections:[],operations:[
      {id:"install",label:"Install reference screw",skill:"screwdrive",executor:"robot",requires:[],parts:["screw"],tools:["driver"],
        recovery:"Stop and inspect",checks:[{id:"secured",kind:"fastener",subject:"screw",fasteningScope:"installed",
          planningFastening:{fastening:"joint",member:"support",program:program(),maximumSeconds:5}}]},
      {id:"inspect",label:"Inspect installation",skill:"inspect",executor:"operator",requires:["install"],parts:["screw"],tools:[],
        recovery:"Rework installation",checks:[{id:"checked",kind:"inspection",subject:"screw"}]}]});
  static function modeled(generation:Int=0):PlanningFasteningReceipt {
    var model=new TighteningModel(new TighteningProgram(program()),{leadMm:1,runDownMm:1,leadInMm:0.5,
      maximumAxisAngle:0.1,springRate:1000,prevailingTorque:0.01,stiffnessNmPerRad:1,stripTorque:0.3});
    var attached=false;
    var process=new ClockedTighteningProcess(model,1,{start:false,screwPresent:true,vacuum:true,angle:0,
      strokeMm:1,radialErrorMm:0,axialErrorMm:0,axisAngle:0,damagedLeadIn:false},() -> attached=true);
    process.start(true);
    for (_ in 0...1000) {process.update(0.01);if (process.reading().result!=ScrewdriverContract.NONE) break;}
    var reading=process.reading();check(reading.result==ScrewdriverContract.OK,"Shared model must accept the synthetic joint");
    process.start(false);process.vacuum(false);
    check(attached && !process.reading().vacuum,"Process must release through its actual attachment owner");
    return {fastener:"screw",programSha256:PlanningFasteningEvidence.programHash(program()),
      result:{fastening:"joint",torqueNm:reading.torqueNm,angle:reading.angle,outcome:reading.result},
      startedAt:1,finishedAt:1+process.elapsedSeconds,socketReleased:!process.reading().vacuum,
      attachedTo:attached ? "support" : "",generation:generation};
  }
  static function evidence(receipt:PlanningFasteningReceipt):Array<AssemblyEvidence>
    return [{checkId:"secured",passed:true,planningFastening:receipt}];
  public static function run():Void {
    var authoring=recipe(),run=new AssemblyRun(authoring,"planning"),accepted=modeled();
    refuses(() -> run.complete("inspect","planning",[{checkId:"checked",passed:true}]));
    refuses(() -> run.complete("install","planning",[{checkId:"secured",passed:true}]));
    for (fault in ["program","member","screw","joint","outcome","torque","angle","short-angle","nan","released","reverse-time","timeout","generation"]) {
      var bad=PlanningFasteningEvidence.copy(accepted);
      switch fault {
        case "program":bad.programSha256="changed";
        case "member":bad.attachedTo="other";
        case "screw":bad.fastener="other";
        case "joint":bad.result.fastening="other";
        case "outcome":bad.result.outcome=ScrewdriverContract.ANGLE_OUT_OF_WINDOW;
        case "torque":bad.result.torqueNm=0.11;
        case "angle":bad.result.angle=11;
        case "short-angle":bad.result.angle=0;
        case "nan":bad.result.angle=Math.NaN;
        case "released":bad.socketReleased=false;
        case "reverse-time":bad.finishedAt=bad.startedAt;
        case "timeout":bad.finishedAt=bad.startedAt+6;
        case "generation":bad.generation=1;
      }
      refuses(() -> run.complete("install","planning",evidence(bad)));
      check(run.completed().length==0,"A refused result must leave every operation pending");
    }
    for (mode in ["simulation","physical","walkthrough"])
      refuses(() -> new AssemblyRun(recipe(),mode).complete("install",mode,evidence(accepted)));
    var mixed=evidence(accepted);mixed[0].fasteningAcquisitions=[];
    refuses(() -> run.complete("install","planning",mixed));
    var policy=authoring.operation("install").checks[0].planningFastening;
    if (policy==null) throw "Missing authored planning policy";
    var settings=policy.program;settings.targetTorque=0.15;
    refuses(() -> new AssemblyRun(authoring,"planning").complete("install","planning",evidence(accepted)));
    run.complete("install","planning",evidence(accepted));
    accepted.result.torqueNm=999;
    var report:Dynamic=haxe.Json.parse(run.report());
    var entries:Array<Dynamic> = cast Reflect.field(report,"evidence");
    var checks:Array<Dynamic> = cast Reflect.field(entries[0],"checks");
    var stored=Reflect.field(Reflect.field(checks[0],"planningFastening"),"result");
    check(Reflect.field(report,"mode")=="planning" && Reflect.field(stored,"torqueNm")==0.1,
      "Report must preserve detached modeled evidence with its explicit domain");
    run.complete("inspect","planning",[{checkId:"checked",passed:true}]);
    check(run.finished(),"Planning process result must unblock dependent recipe operations");
    check(run.invalidate("install").length==2 && !run.finished(),"Rework must invalidate downstream inspection");
    refuses(() -> run.complete("install","planning",evidence(modeled())));
    run.complete("install","planning",evidence(modeled(run.generation)));
    check(run.completed().length==1,"Fresh process execution must qualify the current rework generation");
    Sys.println("Planning recipe: shared process result/attachment, immutable policy, domain separation, faults and rework passed.");
  }
  static function main():Void run();
}
