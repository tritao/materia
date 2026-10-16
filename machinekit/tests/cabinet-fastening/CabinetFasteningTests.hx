import machinekit.assembly.AssemblyRecipe;
import machinekit.assembly.AssemblyRecipe.AssemblyRun;
import robotkit.manipulation.FasteningPolicy;
import robotkit.manipulation.FasteningPolicy.FasteningConfig;
import robotkit.manipulation.FasteningMonitor;
import robotkit.manipulation.FasteningObservation;
import robotkit.manipulation.FasteningPhase;
import robotkit.manipulation.FasteningEvidence;
import robotkit.manipulation.FasteningEvidence.FasteningAcquisition;
import sys.io.Process;
import sys.io.ChildProcess;
import sys.io.File;
import sys.FileSystem;
import haxe.io.Bytes;
import haxe.Json;

/** Host owns every drive request and evaluates actual MuJoCo observations.
 * This fixture begins with an aligned, engaged screw and a coupled driver;
 * neither thread acquisition nor the cabinet operation is credited as complete.
 */
class CabinetFasteningTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function configuration():FasteningConfig return {
    pitchM:0.0005,advanceM:0.003,depthToleranceM:0.0002,leadToleranceM:0.00015,
    driveSpeedRadps:8,targetTorqueNm:0.012,torqueToleranceNm:0.002,
    maximumTorqueNm:0.025,maximumRundownTorqueNm:0.006,minimumClampN:10,maximumClampN:250,
    stableSeconds:0.15,timeoutSeconds:8,maximumSampleAgeSeconds:0.02,
    restAngularSpeedRadps:0.05,restAxialSpeedMps:0.00001,reverseToleranceRad:0.1
  };
  static function policy():FasteningPolicy return new FasteningPolicy(configuration());
  public static function main():Void {
    var args=Sys.args();
    if (args.length < 1 || args.length > 2) throw "Usage: CabinetFasteningTests NATIVE_FIXTURE [REPORT.json]";
    var path=args.length == 2 ? args[1] : "build/evaluation.json";
    if (FileSystem.exists(path)) FileSystem.deleteFile(path);
    FileSystem.createDirectory(path+".artifacts");
    var results:Array<Dynamic> =[];
    for (mode in ["nominal","missing","stripped","early-jam","wrong-lead","incomplete","overload","cancel"])
      results.push(exercise(args[0],mode,path+".artifacts"));
    File.saveContent(path,Json.stringify({version:1,backend:"MuJoCo",scope:"engaged-fastener process fixture",
      startingSetup:["aligned screw engaged in ideal helical joint","driver coupled to screw","fixed seat"],
      exclusions:["robot approach and screw pickup","thread-start acquisition","geometric cross-threading","supplier torque calibration","complete cabinet operation"],
      lengthUnit:"m",angleUnit:"rad",torqueUnit:"N m",forceUnit:"N",policy:policy(),trials:results},null,"\t")+"\n");
    Sys.println("Engaged-fastener process: nominal and seven refusal/cancellation cases passed.");
  }
  static function exercise(executable:String,mode:String,directory:String):Dynamic {
    for (name in ['failure-$mode.json','trial-$mode.json','recipe-$mode.json'])
      if (FileSystem.exists(directory+"/"+name)) FileSystem.deleteFile(directory+"/"+name);
    var input={fixture:mode,policy:policy(),modelSha256:"",nativeExecutableSha256:appHash(File.getBytes(executable))};
    File.saveContent(directory+'/input-$mode.json',Json.stringify(input,null,"\t")+"\n");
    var pipe=new FasteningPipe(executable,mode == "cancel" ? "nominal" : mode,directory+'/model-$mode.xml');
    var monitor=new FasteningMonitor(policy(),"fixture-screw"), trace:Array<Dynamic> =[];
    var last:FasteningObservation=null;
    try {
      for (tick in 0...2000) {
        last=pipe.sample();
        if (tick == 0) {
          input.modelSha256=appHash(File.getBytes(directory+'/model-$mode.xml'));
          File.saveContent(directory+'/input-$mode.json',Json.stringify(input,null,"\t")+"\n");
        }
        if (mode == "cancel" && last.timeSeconds >= 0.75) monitor.cancel();
        var speed=monitor.update(last,last.timeSeconds);
        trace.push({sample:last,acquisition:pipe.acquisition(),requestedSpeedRadps:speed,phase:Std.string(monitor.phase)});
        if (monitor.stopped()) {pipe.step(0); break;}
        pipe.step(speed);
      }
      // The owner continues observing zero-command braking after any terminal
      // result. Merely returning a zero request does not prove stopped hardware.
      var rest:Array<FasteningObservation> =[];
      for (tick in 0...100) {last=pipe.sample(); rest.push(last); if (tick < 99) pipe.step(0);}
      var result:Dynamic={fixture:mode,accepted:monitor.phase == Complete,failure:monitor.failure,
        peakTorqueNm:monitor.peakTorqueNm,advanceM:monitor.advanceM,turns:monitor.turns,
        tighteningStableSeconds:monitor.tighteningStableSeconds,retentionStableSeconds:monitor.stableSeconds,
        retainedClampN:monitor.retainedClampN,trace:trace,stoppedObservations:rest};
      File.saveContent(directory+'/trial-$mode.json',Json.stringify(result,null,"\t")+"\n");
      check(monitor.stopped(),mode+": process did not terminate");
      check(Math.abs(last.angularSpeedRadps) < 0.05 && Math.abs(last.axialSpeedMps) < 0.00001,
        mode+": zero command did not reach measured rest");
      var recipeReport=recipeChecks([for (entry in trace) entry.acquisition],mode == "nominal");
      if (recipeReport != null) File.saveContent(directory+'/recipe-$mode.json',recipeReport+"\n");
      if (mode == "nominal") {
        check(monitor.phase == Complete,"Nominal fastening refused: "+monitor.failure);
        check(last.clampForceN >= policy().minimumClampN,"Clamp was not retained after drive stop");
      } else {
        var reason=switch mode {
          case "missing": "missing";
          case "stripped", "wrong-lead": "rotation and axial";
          case "early-jam": "torque rose before seating";
          case "incomplete": "timed out";
          case "overload": "torque limit";
          case "cancel": "cancelled";
          default: "unknown";
        };
        check(monitor.phase == Failed && monitor.failure != null && monitor.failure.indexOf(reason) >= 0,
          mode+": unexpected outcome "+monitor.failure);
      }
      pipe.close();
      Sys.println(mode+": "+(monitor.phase == Complete ? "measured tightening and retained clamp" : monitor.failure));
      return result;
    } catch (error:Dynamic) {
      File.saveContent(directory+'/failure-$mode.json',Json.stringify({fixture:mode,failure:Std.string(error),trace:trace},null,"\t")+"\n");
      pipe.close(); throw error;
    }
  }
  static function appHash(bytes:Bytes):String {
    var digest=haxe.crypto.Sha256.make(bytes), result=new StringBuf();
    for (i in 0...digest.length) result.add(StringTools.hex(digest.get(i),2).toLowerCase());
    return result.toString();
  }
  static function recipeChecks(samples:Array<FasteningAcquisition>,shouldAccept:Bool):Null<String> {
    // This is an isolated, engaged-screw operation. It never completes the
    // cabinet's two-screw operation or bypasses its placement prerequisite.
    var recipe=new AssemblyRecipe({version:AssemblyRecipe.VERSION,product:"engaged-fastener-fixture",lengthUnit:"mm",
      parts:["fixture-screw"],tools:["fixture-driver"],connections:[],operations:[{
        id:"drive",label:"Drive engaged fixture screw",skill:"screwdrive",executor:"robot",requires:[],
        parts:["fixture-screw"],tools:["fixture-driver"],recovery:"Stop and inspect",
        checks:[{id:"secured",kind:"fastener",subject:"fixture-screw",fasteningScope:"drive-stop",fasteningPolicy:configuration(),fasteningTorqueSource:Actuator}]
      }]});
    var run=new AssemblyRun(recipe,"simulation");
    var rejected=false;
    try run.complete("drive","simulation",[{checkId:"secured",passed:true}]) catch (_:Dynamic) rejected=true;
    check(rejected && !run.finished(),"A passing boolean cannot complete a fastener check");
    if (!shouldAccept) {
      rejected=false;
      try run.complete("drive","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:samples}]) catch (_:Dynamic) rejected=true;
      check(rejected && !run.finished(),"A refused physical process trace completed its recipe operation");
      return null;
    }
    rejected=false;
    try run.complete("drive","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:samples.slice(0,samples.length-1)}]) catch (_:Dynamic) rejected=true;
    check(rejected && !run.finished(),"A truncated retention trace completed its recipe operation");
    var unacknowledged=[for (s in samples) FasteningEvidence.copy(s)];
    for (sample in unacknowledged) sample.observation.driveStopped=false;
    rejected=false;
    try run.complete("drive","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:unacknowledged}]) catch (_:Dynamic) rejected=true;
    check(rejected && !run.finished(),"Rest and retained clamp without applied-zero acknowledgement completed a fastener");
    for (fault in ["receipt-age","receipt-clock","receipt-order","source-clock","provenance","domain","sequence","sequence-overflow","trailing"]) {
      var changed=[for (s in samples) FasteningEvidence.copy(s)];
      switch fault {
        case "receipt-age": changed[1].receivedAt+=configuration().maximumSampleAgeSeconds*2;
        case "receipt-clock": changed[1].receivedClock="unmapped-host-clock";
        case "receipt-order": changed[0].receivedAt+=configuration().maximumSampleAgeSeconds*0.75;
        case "source-clock": changed[1].observation.sourceClock="changed";changed[1].receivedClock="changed";
        case "provenance": changed[1].torqueSource=ProcessModel;
        case "domain": changed[1].domain="physical";
        case "sequence": changed[1].sequence=changed[0].sequence;
        case "sequence-overflow": changed[1].sequence="18446744073709551617";
        case "trailing": changed.push(FasteningEvidence.copy(changed[changed.length-1]));
      }
      rejected=false;
      try run.complete("drive","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:changed}]) catch (_:Dynamic) rejected=true;
      check(rejected && !run.finished(),fault+": altered acquisition envelope completed its recipe operation");
    }
    var physicalRun=new AssemblyRun(recipe,"physical");
    rejected=false;
    try physicalRun.complete("drive","physical",[{checkId:"secured",passed:true,fasteningAcquisitions:samples}]) catch (_:Dynamic) rejected=true;
    check(rejected && !physicalRun.finished(),"Simulation acquisitions completed a physical operation");
    var other=AssemblyRecipe.decode(recipe.encode());
    other.data.parts=["different-screw"]; other.operation("drive").parts=["different-screw"];
    other.operation("drive").checks[0].subject="different-screw";
    var otherRun=new AssemblyRun(other,"simulation");
    rejected=false;
    try otherRun.complete("drive","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:samples}]) catch (_:Dynamic) rejected=true;
    check(rejected && !otherRun.finished(),"A fixture trace completed a different fastener");
    // Mutating authoring limits cannot relax the bound run's process gate.
    recipe.operation("drive").checks[0].fasteningPolicy.targetTorqueNm=1;
    run.complete("drive","simulation",[{checkId:"secured",passed:true,fasteningAcquisitions:samples}]);
    var report=run.report();
    check(run.finished(),"Measured fixture trace did not complete the bound fixture operation");
    var originalTorque=samples[0].observation.torqueNm;
    samples[0].observation.torqueNm=123;
    check(run.report() == report,"Caller mutation changed accepted fastening evidence");
    samples[0].observation.torqueNm=originalTorque;
    var originalReceipt=samples[0].receivedAt;
    samples[0].receivedAt=100;
    check(run.report() == report,"Caller mutation changed accepted acquisition receipt evidence");
    samples[0].receivedAt=originalReceipt;
    var persisted:Dynamic=Json.parse(report);
    check(Reflect.field(persisted,"version")==AssemblyRun.REPORT_VERSION,"Acquisition-aware assembly reports need their new format version");
    var persistedEvidence:Array<Dynamic> = Reflect.field(persisted,"evidence");
    var persistedChecks:Array<Dynamic> = Reflect.field(persistedEvidence[0],"checks");
    var persistedAcquisitions:Array<Dynamic> = Reflect.field(persistedChecks[0],"fasteningAcquisitions");
    check(Reflect.field(persistedAcquisitions[0],"sequence")==samples[0].sequence &&
      Reflect.field(persistedAcquisitions[0],"receivedClock")==samples[0].receivedClock &&
      Reflect.field(persistedAcquisitions[0],"torqueSource")=="actuator",
      "Serialized assembly evidence lost acquisition identity, receipt clock or torque provenance");
    return report;
  }

}

private class FasteningPipe {
  final process:ChildProcess;
  final buffer:Bytes=Bytes.alloc(4096);
  var pending:String="";
  var latest:Null<FasteningAcquisition>;
  public function acquisition():FasteningAcquisition {
    if (latest == null) throw "No received fastening acquisition";
    return FasteningEvidence.copy(latest);
  }
  public function new(executable:String,mode:String,modelPath:String) {process=Process.spawn(executable,[mode,modelPath]);}
  public function step(speed:Float):Void {write('step $speed\n');}
  function write(text:String):Void {
    var bytes=Bytes.ofString(text), offset=0, deadline=Sys.time()+5;
    while (offset < bytes.length) {
      if (Sys.time() > deadline) throw "Fastening fixture command timeout";
      var count=process.writeStdin(bytes,offset,bytes.length-offset);
      offset+=count;
      if (count == 0) Sys.sleep(0.001);
    }
  }
  public function sample():FasteningObservation {
    var data=readData();
    function number(object:Dynamic,key:String):Float {
      var value:Dynamic=Reflect.field(object,key);
      if (!Std.isOfType(value,Float) && !Std.isOfType(value,Int)) throw "Invalid native numeric sample: "+key;
      return value;
    }
    for (key in ["sequence","sourceClock","fastenerId"])
      if (!Std.isOfType(Reflect.field(data,key),String)) throw "Invalid native source identity or sequence";
    for (key in ["present","driveStopped"])
      if (!Std.isOfType(Reflect.field(data,key),Bool)) throw "Invalid native presence or applied-zero acknowledgement";
    var sample:FasteningObservation={sourceClock:Reflect.field(data,"sourceClock"),fastenerId:Reflect.field(data,"fastenerId"),
      present:Reflect.field(data,"present"),driveStopped:Reflect.field(data,"driveStopped"),
      timeSeconds:number(data,"timeSeconds"),angleRad:number(data,"angleRad"),advanceM:number(data,"advanceM"),
      angularSpeedRadps:number(data,"angularSpeedRadps"),axialSpeedMps:number(data,"axialSpeedMps"),
      torqueNm:number(data,"torqueNm"),clampForceN:number(data,"clampForceN")};
    write("clock\n");
    var receipt=readData();
    if (Reflect.field(receipt,"kind") != "clock" || !Std.isOfType(Reflect.field(receipt,"sourceClock"),String))
      throw "Native fastening fixture did not provide its independently queried receipt clock";
    latest={domain:"simulation",sequence:Reflect.field(data,"sequence"),receivedClock:Reflect.field(receipt,"sourceClock"),
      receivedAt:number(receipt,"timeSeconds"),torqueSource:Actuator,observation:sample};
    return sample;
  }
  function readData():Dynamic {
    var deadline=Sys.time()+5;
    while (true) {
      var newline=pending.indexOf("\n");
      if (newline >= 0) {
        var line=pending.substr(0,newline); pending=pending.substr(newline+1);
        return Json.parse(line);
      }
      var count=process.readStdout(buffer,0,buffer.length);
      if (count > 0) pending+=buffer.sub(0,count).toString();
      else if (count == -1 || process.pollExit() >= 0) {
        var errors=process.readStderr(buffer,0,buffer.length);
        throw "Fastening fixture exited: "+(errors > 0 ? buffer.sub(0,errors).toString() : "no diagnostic");
      } else Sys.sleep(0.001);
      if (pending.length > 65536 || Sys.time() > deadline) throw "Fastening fixture feedback timeout or oversized packet";
    }
    return null;
  }
  public function close():Void {process.close();}
}
