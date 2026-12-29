package materia.machine.screwdriving;

import materia.machine.component.ComponentFacet;
import materia.machine.component.MachineComponent;

/** Spindle torque, speed, compliant feed travel and spring rate for `ScrewdriverFacet`. */
typedef ScrewdriverRatings = {
  maxTorque:Float,
  maxSpeed:Float,
  strokeMm:Float,
  springRate:Float
}

/** Carrier-relative joint and encoder identifiers for `ScrewdriverFacet`. */
typedef ScrewdriverMechanism = {
  feedJoint:String,
  spindleJoint:String,
  strokeEncoder:String
}

/** Spindle capacity in Nm and rad/s, feed travel in mm and spring rate in N/mm. */
class ScrewdriverFacet implements ComponentFacet {
  public final maxTorque:Float;
  public final maxSpeed:Float;
  public final strokeMm:Float;
  public final springRate:Float;
  /** Joint and encoder names relative to the carrier's assembly scope. */
  public final feedJoint:String;
  public final spindleJoint:String;
  public final strokeEncoder:String;

  public function new(public final tcpConnector:String,
      public final controlPort:String,
      ratings:ScrewdriverRatings,
      public final bit:ScrewdriverBit,
      mechanism:ScrewdriverMechanism) {
    this.maxTorque = ratings.maxTorque;
    this.maxSpeed = ratings.maxSpeed;
    this.strokeMm = ratings.strokeMm;
    this.springRate = ratings.springRate;
    this.feedJoint = mechanism.feedJoint;
    this.spindleJoint = mechanism.spindleJoint;
    this.strokeEncoder = mechanism.strokeEncoder;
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
