import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneSimulationProfile;
import materia.project.SceneSimulationProfile.SimulationProfile;

class SceneSimulationTests {
  static function check(value:Bool,message:String):Void {if (!value) throw message;}
  static function rejects(action:Void->Void,label:String="authored"):Void {
    var refused=false;try action() catch (_:Dynamic) refused=true;
    check(refused,"Invalid simulation profile was accepted: "+label);
  }
  public static function run(data:SceneArtifactData):Void {
    var empty:Array<Dynamic> = [];
    var invalidObjects:Array<Dynamic> = [null,true,1,"invalid",empty];
    for (raw in invalidObjects) rejects(() -> {SceneSimulationProfile.decode(raw);},"non-object");
    var profile:SimulationProfile={backend:"mujoco",timestepSeconds:0.001,physicsSubsteps:8,
      integrator:"implicit-fast",frictionCone:"elliptic",jacobian:"sparse",solverIterations:100,lineSearchIterations:50,
      frictionImpedanceRatio:10,noSlipIterations:1,noSlipTolerance:1e-12,
      solverMemoryBytes:"9007199254740993",contactWindows:true};
    data.project={dynamicParts:[],motions:[],simulation:profile};
    var saved=SceneArtifact.encode(data),restored=SceneArtifact.decode(saved).project;
    if (restored==null || restored.simulation==null) throw "Scene lost its simulation profile";
    var decoded=restored.simulation;
    check(decoded.solverMemoryBytes=="9007199254740993" && decoded.timestepSeconds==0.001 &&
      decoded.physicsSubsteps==8 && decoded.jacobian=="sparse" && decoded.noSlipIterations==1 && decoded.noSlipTolerance==1e-12 &&
      decoded.integrator=="implicit-fast" && decoded.frictionCone=="elliptic" && decoded.contactWindows==true &&
      decoded.solverIterations==100 && decoded.lineSearchIterations==50 && decoded.frictionImpedanceRatio==10,
      "Portable solver values, including decimal 64-bit memory, must survive scene round-trip");
    decoded.noSlipIterations=0;
    check(profile.noSlipIterations==1,"Decoded simulation settings must be detached");
    var copied=SceneSimulationProfile.copy(profile);copied.physicsSubsteps=1;
    check(profile.physicsSubsteps==8,"Copied simulation settings must be detached");
    for (fault in ["backend","missing","fraction","negative","nan","infinity","string","integrator","cone","jacobian","unknown",
        "iterations","tolerance","memory-number","memory-overflow","memory-zero","memory-leading","memory-sign",
        "memory-fraction","memory-empty","windows","rk4","impedance","deterministic"]) {
      var raw:Dynamic=haxe.Json.parse(haxe.Json.stringify(profile));
      switch fault {
        case "backend": raw.backend="unavailable";
        case "missing": Reflect.deleteField(raw,"physicsSubsteps");
        case "fraction": raw.physicsSubsteps=1.5;
        case "negative": raw.noSlipIterations=-1;
        case "nan": raw.timestepSeconds=Math.NaN;
        case "infinity": raw.noSlipTolerance=Math.POSITIVE_INFINITY;
        case "string": raw.timestepSeconds="0.001";
        case "integrator": raw.integrator="discrete";
        case "cone": raw.frictionCone="unknown";
        case "jacobian": raw.jacobian="unknown";
        case "unknown": Reflect.setField(raw,"noSlipIteration",8);
        case "iterations": raw.solverIterations=2147483648.0;
        case "tolerance": Reflect.deleteField(raw,"noSlipIterations");
        case "memory-number": raw.solverMemoryBytes=134217728;
        case "memory-overflow": raw.solverMemoryBytes="9223372036854775808";
        case "memory-zero": raw.solverMemoryBytes="0";
        case "memory-leading": raw.solverMemoryBytes="01";
        case "memory-sign": raw.solverMemoryBytes="+1";
        case "memory-fraction": raw.solverMemoryBytes="1.5";
        case "memory-empty": raw.solverMemoryBytes="";
        case "windows": raw.contactWindows=1;
        case "rk4": raw.integrator="rk4";
        case "impedance": raw.frictionCone="pyramidal";
        case "deterministic": raw.backend="deterministic";
      }
      rejects(() -> {SceneSimulationProfile.decode(raw);},fault);
      // Dynamic invalid JSON is rejected before typed profile construction.
    }
    var invalid=SceneSimulationProfile.copy(profile);invalid.physicsSubsteps=0;
    data.project={dynamicParts:[],motions:[],simulation:invalid};
    rejects(() -> {SceneArtifact.encode(data);});
    invalid.physicsSubsteps=8;invalid.backend="unavailable";
    rejects(() -> {SceneArtifact.encode(data);});
    invalid.backend="mujoco";invalid.solverMemoryBytes="9223372036854775808";
    rejects(() -> {SceneArtifact.encode(data);});
    data.project={dynamicParts:[],motions:[],simulation:{backend:"deterministic",timestepSeconds:0.01,physicsSubsteps:1}};
    var deterministic=SceneArtifact.decode(SceneArtifact.encode(data)).project;
    if (deterministic==null || deterministic.simulation==null) throw "Deterministic scene lost its profile";
    check(deterministic.simulation.backend=="deterministic",
      "Deterministic profile must survive round-trip without MuJoCo options");
    data.project={dynamicParts:[],motions:[]};
    var defaults=SceneArtifact.decode(SceneArtifact.encode(data)).project;
    check(defaults!=null && defaults.simulation==null,
      "Scenes without authored profiles retain their default behavior");
    Sys.println("Simulation profiles: portable scene settings, exact memory strings, detached copies and invalid-setting refusals passed.");
  }
}
