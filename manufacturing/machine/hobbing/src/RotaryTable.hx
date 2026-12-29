package materia.machine.hobbing;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.motion.CrossedRollerBearing;
import materia.machine.motion.RotaryEncoderRing;
import materia.machine.motion.TorqueMotor;

/** C-axis package. Joint units rad/rad/s/N m. The clamp is hardware, not active motion coupling. */
class RotaryTable extends MachineAssembly implements materia.machine.assembly.PrecisionRotaryAxis {
  public final motor:TorqueMotor;
  public final bearing:CrossedRollerBearing;
  public final encoder:RotaryEncoderRing;
  public final clamp:RotaryClamp;
  public function new(?motor:TorqueMotor,
      ?bearing:CrossedRollerBearing, ?encoder:RotaryEncoderRing, ?clamp:RotaryClamp) {
    super();
    this.motor = motor ?? TorqueMotor();
    this.bearing = bearing ?? CrossedRollerBearing();
    this.encoder = encoder ?? RotaryEncoderRing();
    this.clamp = clamp ?? RotaryClamp();
    final large = this.bearing.parameterNumber("outside") == 220;
    if (this.motor.parameterNumber("outside") > 150 || this.motor.parameterNumber("height") > 45 || (!large
      && this.bearing.parameterNumber("outside") != 120) || this.bearing.parameterNumber("height") != (large ? 20 : 16)
      || this.encoder.parameterNumber("outside") > 130 || this.encoder.parameterNumber("height") > 8
      || this.clamp.parameterNumber("height") > 10) {
      throw "rotary table reference seats do not fit installed parts";
    }
    addComponent("housing",
      TableHousing(large ? ComponentValues().setNumber("outside", 270).setNumber("bearingSeat",
      220).setNumber("bearingWidth",
      20) : null));
    attach("motor", this.motor, 0);
    attach("bearing", this.bearing, 45);
    attach("clamp", this.clamp, 80);
    attach("encoder", this.encoder, 90);
    addComponent("platen",
      TablePlaten(large ? ComponentValues().setNumber("outside", 240).setNumber("bore",
      40).setNumber("faceBoltPcd",
      160).setNumber("stemDiameter",
      200).setNumber("stemBore",
      160).setNumber("stemHeight",
      33) : ComponentValues().setNumber("bore",
      40).setNumber("faceBoltPcd",
      120)));
    addMemberConnector("housing", "platenSeat", AssemblyFrames.axial(0, 0, 98));
    addMateOnAxis("C",
      Continuous,
      "housing",
      "platenSeat",
      "platen",
      "axis",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {
          lower: null,
          upper: null,
          velocity: this.motor.maxSpeed,
          effort: this.motor.peakTorque,
          acceleration: 10,
          assumptions: (this.motor.ratingsBasis == Assumed ? [
            {quantity: "speed limit", label: "assumed direct motor rating"},
            {quantity: "effort limit", label: "assumed peak motor torque"}
          ] : []).concat([{
            quantity: "acceleration limit",
            label: "assumed table positioning limit 10 rad/s²"
          }])
        }
      });
    addEncoder("table-angle", "C", "encoder");
    exposeConnector("mount", "housing", "mount");
    exposeConnector("work", "platen", "top");
  }
  function attach(id:String, part:MachineComponent, z:Float):Void {
    addComponent(id, part);
    addMemberConnector("housing", id + "Seat", AssemblyFrames.axial(0, 0, z));
    addMate(id + "-mount", Fixed, "housing", id + "Seat", id, "mount");
  }
  public function assembly():MachineAssembly return this;
  public function specification():materia.machine.motion.RotaryAxisSpec {
    final v =
      materia.machine.component.ComponentRecipeSupport.resolve(materia.machine.motion.RotaryAxisSpec.parameters());
    // The existing built assembly retains its own assumed engineering values.
    for (row in materia.machine.motion.RotaryAxisSpec.defaults()) {
      v.setToken(row.name + "Basis",
        "Assumed").setToken(row.name + "Reason",
        "Built-up reference assembly; constituent engineering assumptions, not catalogue qualification.");
    }
    v.setNumber("height", 118).setNumber("faceDiameter",
      components().filter(m -> m.id == "platen")[0].component.parameterNumber("outside")).setNumber("bore",
      40).setNumber("housingDiameter",
      components().filter(m -> m.id == "housing")[0].component.parameterNumber("outside"))
      .setNumber("centeringDiameter",
      0).setNumber("facePcd",
      components().filter(m -> m.id == "platen")[0].component.parameterNumber("faceBoltPcd")).setNumber("radialRunout",
      bearing.radialRunout).setNumber("axialRunout",
      bearing.axialRunout).setNumber("momentStiffness",
      bearing.parameterNumber("momentStiffness")).setNumber("pivotBelowFace",
      65).setNumber("absoluteAccuracy",
      encoder.angularAccuracy).setNumber("encoderCounts",
      encoder.parameterCount("countsPerRevolution")).setNumber("continuousTorque",
      motor.continuousTorque).setNumber("peakTorque",
      motor.peakTorque).setNumber("ratedSpeed",
      motor.ratedSpeed).setNumber("maxSpeed",
      motor.maxSpeed).setNumber("rotorInertia",
      motor.rotorInertia).setNumber("coggingTorque",
      motor.coggingTorque).setNumber("sealDrag",
      0).setNumber("sealDragRipple",
      0).setNumber("torqueConstant",
      motor.parameterNumber("torqueConstant")).setNumber("backEmfConstant",
      motor.parameterNumber("backEmfConstant")).setNumber("mass",
      massProperties().mass).setNumber("rotatingMass",
      components().filter(m -> m.id == "platen")[0].component.massProperties().mass).setNumber("continuousCurrent",
      motor.continuousTorque / motor.parameterNumber("torqueConstant")).setNumber("peakCurrent",
      motor.peakTorque / motor.parameterNumber("torqueConstant"));
    v.setToken("massBasis", "Derived").setToken("massReason",
      "CAD volumes x declared densities; constituent densities and geometry carry their own assumptions.")
      .setToken("rotatingMassBasis",
      "Derived").setToken("rotatingMassReason",
      "Built platen CAD mass, not purchased internals.");
    return materia.machine.motion.RotaryAxisSpec(v, "motor", "encoder", "bearing");
  }
  public function jointTorque(motorTorque:Float):Float return motor.jointTorque(motorTorque);
}
