package machinekit.structural;

import machinekit.assembly.Diagnostics;
import machinekit.component.ComponentFacet;
import machinekit.component.MachineComponent;

enum abstract CastingCollisionStatus(String) to String {
  var Supported = "supported";
  var Unsupported = "unsupported";
}

/** Explicit qualification of the exact collision model, separate from CAD availability. */
class CastingCollisionQualification implements ComponentFacet {

  public function new(public final status:CastingCollisionStatus, public final reason:String) {}

  public function check(component:MachineComponent):Void {
    if (!component.hasGeometry() || reason == ""
      || (status != Supported && status != Unsupported)) {
      throw "Invalid casting collision qualification";
    }
    if ((machinekit.component.CollisionHullFacet.of(component)
      != null) != (status == Supported)) {
      throw "Casting collision qualification disagrees with its collision model";
    }
  }

  public function diagnostics(subject:String):Diagnostics {
    final result = Diagnostics();
    if (status == Unsupported) result.error("casting.collision-hull.unsupported", subject, describe());
    return result;
  }

  public function describe():String return "Casting collision hull " + status + ": " + reason;
}
