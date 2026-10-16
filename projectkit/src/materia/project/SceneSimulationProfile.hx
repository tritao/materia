package materia.project;

/** Authored numerical settings, independent of native backend bindings.
 * Memory is a canonical decimal string so portable JSON preserves all 64 bits.
 * Omitted solver fields retain backend defaults; they are not qualifications.
 */
typedef SimulationProfile = {
  var backend:String;
  var timestepSeconds:Float;
  var physicsSubsteps:Int;
  @:optional var integrator:String;
  @:optional var frictionCone:String;
  @:optional var jacobian:String;
  @:optional var solverIterations:Int;
  @:optional var lineSearchIterations:Int;
  @:optional var frictionImpedanceRatio:Float;
  @:optional var noSlipIterations:Int;
  @:optional var noSlipTolerance:Float;
  @:optional var solverMemoryBytes:String;
  @:optional var contactWindows:Bool;
}

class SceneSimulationProfile {
  static final fields = ["backend","timestepSeconds","physicsSubsteps","integrator","frictionCone","jacobian",
    "solverIterations","lineSearchIterations","frictionImpedanceRatio","noSlipIterations","noSlipTolerance",
    "solverMemoryBytes","contactWindows"];

  static function positive(raw:Dynamic,name:String):Null<Float> {
    var value:Dynamic=Reflect.field(raw,name);
    if (value==null) return null;
    if ((!Std.isOfType(value,Float) && !Std.isOfType(value,Int)) || !Math.isFinite(value) || value<=0)
      throw 'Simulation profile "$name" must be finite and positive';
    return value;
  }
  static function integer(raw:Dynamic,name:String,minimum:Int):Null<Int> {
    var value:Dynamic=Reflect.field(raw,name);
    if (value==null) return null;
    if (!Std.isOfType(value,Float) && !Std.isOfType(value,Int))
      throw 'Simulation profile "$name" must be numeric';
    var number:Float=value;
    if (!Math.isFinite(number) || number<minimum || number>2147483647.0 || number!=Math.floor(number))
      throw 'Simulation profile "$name" must be an integer >= $minimum';
    return Std.int(number);
  }
  static function choice(raw:Dynamic,name:String,choices:Array<String>):Null<String> {
    var value:Dynamic=Reflect.field(raw,name);
    if (value==null) return null;
    if (!Std.isOfType(value,String) || choices.indexOf(value)<0)
      throw 'Simulation profile "$name" is unsupported';
    return value;
  }
  public static function copy(profile:SimulationProfile):SimulationProfile return decode(profile);

  /** Validate authored values as well as decoded JSON; never coerce strings,
   * fractions, unknown options or an unsupported backend into default settings.
   */
  public static function decode(raw:Dynamic):SimulationProfile {
    if (raw==null || !Reflect.isObject(raw) || Std.isOfType(raw,Array) || Std.isOfType(raw,String))
      throw "Simulation profile must be an object";
    for (name in Reflect.fields(raw)) if (fields.indexOf(name)<0) throw 'Unknown simulation profile setting "$name"';
    var backend=choice(raw,"backend",["deterministic","mujoco"]);
    var dt=positive(raw,"timestepSeconds"),substeps=integer(raw,"physicsSubsteps",1);
    if (backend==null || dt==null || substeps==null)
      throw "Simulation profile needs a backend, timestep and physics substep floor";
    var integrator=choice(raw,"integrator",["default","euler","implicit-fast","rk4"]);
    var cone=choice(raw,"frictionCone",["default","pyramidal","elliptic"]);
    var jacobian=choice(raw,"jacobian",["auto","dense","sparse"]);
    var solver=integer(raw,"solverIterations",0),search=integer(raw,"lineSearchIterations",0);
    var impedance=positive(raw,"frictionImpedanceRatio"),noslip=integer(raw,"noSlipIterations",0);
    var tolerance=positive(raw,"noSlipTolerance");
    var memory:Dynamic=Reflect.field(raw,"solverMemoryBytes"),windows:Dynamic=Reflect.field(raw,"contactWindows");
    if (memory!=null) {
      if (!Std.isOfType(memory,String) || memory.length==0 || memory.length>19 || memory.charAt(0)=="0")
        throw "Simulation solver memory must be a positive canonical decimal 64-bit string";
      var text:String=memory;
      for (i in 0...text.length) if (text.charCodeAt(i)<48 || text.charCodeAt(i)>57)
        throw "Simulation solver memory must be a positive canonical decimal 64-bit string";
      if (text.length==19 && text>"9223372036854775807") throw "Simulation solver memory exceeds signed 64-bit storage";
    }
    if (windows!=null && !Std.isOfType(windows,Bool)) throw "Simulation contact windows must be a boolean";
    if (tolerance!=null && noslip==null) throw "Simulation NoSlip tolerance needs an explicit iteration count";
    if (impedance!=null && cone!="elliptic") throw "Simulation friction impedance needs an explicit elliptic cone";
    if (windows==true && integrator=="rk4") throw "Applied contact windows do not support RK4";
    if (backend=="deterministic" && ((integrator!=null && integrator!="default") ||
        (cone!=null && cone!="default") || jacobian!=null || solver!=null || search!=null || impedance!=null || noslip!=null ||
        tolerance!=null || memory!=null || windows!=null))
      throw "Deterministic simulation cannot apply MuJoCo solver settings";
    return {backend:backend,timestepSeconds:dt,physicsSubsteps:substeps,integrator:integrator,frictionCone:cone,jacobian:jacobian,
      solverIterations:solver,lineSearchIterations:search,frictionImpedanceRatio:impedance,noSlipIterations:noslip,
      noSlipTolerance:tolerance,solverMemoryBytes:memory,contactWindows:windows};
  }
}
