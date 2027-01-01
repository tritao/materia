package materia.arch;

import materia.arch.ServiceLayout.ServicePoint;

/** Derived MEP conduit or pipe run with resolved 3D vertices returned by `MepExtension.routeMepIntent`. */
struct ServiceRunSpec {
  public final id:String;
  public final label:String;
  public final system:String;
  public final diameter:Int;
  public final points:Array<ServicePoint>;
}

/** Optional routing of the declarative `mepCircuit` and `mepPipe` intent of a plan, attached as a `BuildingExtension`. */
interface MepExtension extends BuildingExtension {
  function routeMepIntent(plan:Plan):Result<Array<ServiceRunSpec>, String>;
}
