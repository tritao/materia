package materia.robot.manipulation;

/**
 * Reference velocity request adapter for the isolated engaged-screw fixture.
 * This is not a second owner for ProcessKit's screwdriver runner. A caller must
 * apply zero on stop/refusal and independently supervise the actuator.
 */
class FasteningMonitor extends FasteningAcceptance {
  public function new(policy:FasteningPolicy, fastenerId:String) super(policy, fastenerId);

  public function update(sample:FasteningObservation, nowSeconds:Float):Float {
    observe(sample, nowSeconds);
    return phase == Rundown || phase == Tightening ? policy.driveSpeedRadps : 0;
  }
}
