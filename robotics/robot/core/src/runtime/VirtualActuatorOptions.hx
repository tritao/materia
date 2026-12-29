package materia.robot.runtime;

/** Optional step-timing, feedback-mapping, and hold-spring parameters for a virtual actuator. */
typedef VirtualActuatorConfig = {
  ?minStepTicks:Int,
  ?directionSetupTicks:Int,
  ?skewBound:Float,
  ?feedbackJointIndex:Int,
  ?feedbackRatio:Float,
  ?feedbackOffset:Float,
  ?holdStiffness:Float,
  ?holdInertia:Float
}

/** One ordered RKD6 channel and its SimpleTransmission into a model joint. */
class VirtualActuatorOptions {
  /** The least whole step-tick periods between steps (`StepTicks`). */
  public final minStepTicks:Int;
  public final directionSetupTicks:Int;
  public final skewBound:Float;
  public final feedbackJointIndex:Int;
  public final feedbackRatio:Float;
  public final feedbackOffset:Float;
  /**
   * How stiffly the actuator holds the joint it measures, in that joint's coordinate (N/m or N m/rad), and the inertia
   * that joint turns, kg or kg m^2 (`MotorHold`: a stepper's torque-angle stiffness, whatever its load). Zero stiffness, a
   * motor with no model, keeps the simulation's generic position law.
   */
  public final holdStiffness:Float;
  public final holdInertia:Float;

  /** The critical damping of the hold on the inertia it carries. */
  public function holdDamping():Float return holdStiffness > 0.0 ? 2.0 * Math.sqrt(holdStiffness * holdInertia) : 0.0;

  /** The longest physics step the hold's spring is stable under (it is integrated explicitly), seconds; infinite without one. */
  public function holdInterval():Float return holdStiffness
    > 0.0 ? 0.5 * Math.sqrt(holdInertia / holdStiffness) : Math.POSITIVE_INFINITY;

  public function new(public final id:String,
      public final jointIndex:Int,
      public final ratio:Float,
      public final offset:Float,
      public final stepsPerUnit:Float,
      ?config:VirtualActuatorConfig) {
    final minStepTicks = config?.minStepTicks ?? 1;
    final directionSetupTicks = config?.directionSetupTicks ?? 0;
    final skewBound = config?.skewBound ?? 0.0;
    final feedbackJointIndex = config?.feedbackJointIndex ?? -1;
    final feedbackRatio = config?.feedbackRatio ?? 1.0;
    final feedbackOffset = config?.feedbackOffset ?? 0.0;
    final holdStiffness = config?.holdStiffness ?? 0.0;
    final holdInertia = config?.holdInertia ?? 0.0;
    if (id == null) throw "Invalid virtual actuator configuration";
    final idBytes = id.utf8Bytes();
    if (idBytes.length == 0 || idBytes.length > 63 || jointIndex < 0 || jointIndex >= 64
      || !Math.isFinite(ratio) || ratio == 0.0 || !Math.isFinite(offset) || !Math.isFinite(stepsPerUnit)
      || stepsPerUnit <= 0.0 || minStepTicks < 1 || directionSetupTicks < 0 || directionSetupTicks > 65535
      || !Math.isFinite(skewBound) || skewBound < 0.0) {
      throw "Invalid virtual actuator configuration";
    }
    for (i in 0...idBytes.length) {
      if (idBytes.get(i) < 33
        || idBytes.get(i) > 126) {
        throw "Virtual actuator ID must be printable ASCII";
      }
    }
    this.minStepTicks = minStepTicks;
    this.directionSetupTicks = directionSetupTicks;
    this.skewBound = skewBound;
    if (feedbackJointIndex < -1 || feedbackJointIndex >= 64 || !Math.isFinite(feedbackRatio)
      || feedbackRatio == 0.0 || !Math.isFinite(feedbackOffset)) {
      throw "Invalid physical feedback mapping";
    }
    this.feedbackJointIndex = feedbackJointIndex;
    this.feedbackRatio = feedbackRatio;
    this.feedbackOffset = feedbackOffset;
    if (!Math.isFinite(holdStiffness)
      || holdStiffness < 0.0 || !Math.isFinite(holdInertia) || holdInertia < 0.0 || (holdStiffness > 0.0
      && holdInertia <= 0.0)) {
      throw "A hold needs a finite stiffness and the inertia it carries";
    }
    this.holdStiffness = holdStiffness;
    this.holdInertia = holdInertia;
  }
}
