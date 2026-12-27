package machinekit.screwdriving;

import machinekit.component.ComponentFacet;
import machinekit.component.MachineComponent;

/** Spindle capacity in Nm and rad/s, feed travel in mm and spring rate in N/mm. */
class ScrewdriverFacet implements ComponentFacet {
  /** Joint and encoder names relative to the carrier's assembly scope. */
  public final feedJoint:String;

  public function new(public final tcpConnector:String,
      public final controlPort:String,
      public final maxTorque:Float,
      public final maxSpeed:Float,
      public final strokeMm:Float,
      public final springRate:Float,
      public final bit:ScrewdriverBit,
      feedJoint:String,
      public final spindleJoint:String,
      public final strokeEncoder:String) {
    this.feedJoint = feedJoint;
  }
  public function check(component:MachineComponent):Void {
    for (value in [maxTorque, maxSpeed, strokeMm, springRate]) {
      if (!Math.isFinite(value) || value
        <= 0) {
        throw 'Screwdriver "${component.designation}" needs finite positive capacity, stroke and spring rate';
      }
    }
    if (bit == null || feedJoint == null || feedJoint == ""
      || spindleJoint == null || spindleJoint == "" || strokeEncoder == null || strokeEncoder == "") {
      throw 'Screwdriver "${component.designation}" needs its bit, joints and stroke encoder';
    }
    component.connector(tcpConnector);
    final port = component.port(controlPort);
    if (port.kind != Signal
      || port.role != Consumer) {
      throw 'Screwdriver "${component.designation}" needs a signal control inlet';
    }
  }
  public function describe():String return 'screwdriver $maxTorque Nm, $maxSpeed rad/s, $strokeMm mm, $springRate N/mm';

  public static function of(component:MachineComponent):Null<ScrewdriverFacet> {
    for (facet in component.facets()) {
      if (facet is ScrewdriverFacet) return facet;
    }
    return null;
  }
}
