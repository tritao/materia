package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentValues;
import materia.machine.motion.PurchasedRotaryPart;
import materia.machine.motion.RotaryAxisSpec;
/** Purchased DD rotary axis with the same mount/work/C contract as a built table. */
class PurchasedRotaryTable extends MachineAssembly implements PrecisionRotaryAxis {
  public final body:PurchasedRotaryPart;
  public final rotor:PurchasedRotaryPart;
  public function new(?values:ComponentValues) {
    super();
    body = PurchasedRotaryPart(values);
    rotor = PurchasedRotaryPart(body.values().copy().setToken("variant", "rotor"));
    addComponent("housing", body);
    addComponent("platen", rotor);
    addMemberConnector("housing",
      "rotation",
      AssemblyFrames.axial(0, 0, body.axis.number("height") - body.axis.number("faceThickness")));
    addMateOnAxis("C",
      Continuous,
      "housing",
      "rotation",
      "platen",
      "axis",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {
          lower: null,
          upper: null,
          velocity: body.axis.number("maxSpeed"),
          effort: body.axis.number("peakTorque"),
          acceleration: 10,
          assumptions: [{quantity: "acceleration limit", label: "assumed positioning acceleration 10 rad/s²"}]
        }
      });
    exposeConnector("mount", "housing", "mount");
    exposeConnector("work", "platen", "top");
    for (port in ["air", "encoderCable", "driverAc", "clampRelease", "clampReleased", "rotaryUnion"]) {
      exposePort(port,
        "housing",
        port);
    }
  }
  public function assembly():MachineAssembly return this;
  public function specification():RotaryAxisSpec return body.axis;
}
