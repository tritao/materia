package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentValues;
import materia.machine.motion.ErobActuatorData as D;
import materia.machine.motion.ErobActuatorPart;

/**
 * An eRob 110 integrated actuator: fixed `housing` and turning `output` joined by one revolute joint `A` (named by
 * `joint`) about the hollow axis. The joint is continuous, as the flange turns without end stops, its effort limit
 * is the ratio's start-stop peak torque and its speed limit the rated output speed on a 48 V bus (a `range` makes it a
 * revolute joint with that stop). The output
 * encoder is registered as the joint's feedback. Exposed connectors: `seat` (the housing's front face) and
 * `output` (the output mounting face); exposed ports: `power` (48 V DC) and `bus`.
 */
class ErobActuator extends MachineAssembly {
  public final housing:ErobActuatorPart;
  public final output:ErobActuatorPart;
  public final jointId:String;

  /** `acceleration` (rad/s^2, assumed by the application) is the joint's limit; without it none is stated. `range` limits the joint to +-`range` rad (a stop in the application); without it the flange turns without end. */
  public function new(ratio:Int = 100, encoderBits:Int = 20, brake:Bool = true, joint:String = "A",
      ?overrides:ComponentValues, ?range:Float, ?acceleration:Float) {
    super();
    jointId = joint;
    final values = overrides?.copy() ?? ComponentValues();
    values.setToken("ratio", '$ratio').setToken("encoderBits", '$encoderBits').setBoolean("brake",
      brake);
    housing = ErobActuatorPart(values.copy().setToken("variant", ErobActuatorPart.HOUSING));
    output = ErobActuatorPart(values.copy().setToken("variant", ErobActuatorPart.OUTPUT));
    addComponent("housing", housing);
    addComponent("output", output);
    addMemberConnector("housing", "rotation", AssemblyFrames.axial(0, 0, 0));
    final row = housing.ratioRow;
    addMateOnAxis(joint,
      range == null ? AssemblyJointType.Continuous : AssemblyJointType.Revolute,
      "housing",
      "rotation",
      "output",
      "axis",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {
          lower: range == null ? null : -range,
          upper: range,
          velocity: housing.ratedSpeed(),
          effort: row.peakTorque,
          acceleration: acceleration,
          assumptions: [{
            quantity: "acceleration limit",
            label: acceleration == null
              ? "not published; set by the controller profile" : "not published; stated by the application (assumed)"
          }]
        }
      });
    addEncoder(joint + "-encoder", joint, "housing");
    exposeConnector("seat", "housing", "seat");
    exposeConnector("output", "output", "face");
    exposePort("power", "housing", "power");
    exposePort("bus", "housing", "bus");
  }

  /** The actuator record for this joint at `volts` on the bus. */
  public function actuator(id:String,
      volts:Float = D.BUS_VOLTS):materia.assembly.AssemblyDefinition.AssemblyActuator return housing.actuator(id,
    jointId, volts, 1.0);
}
