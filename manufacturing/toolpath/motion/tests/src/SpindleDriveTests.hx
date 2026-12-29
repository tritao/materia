import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeJointCouplingBlueprint;
import materia.robot.runtime.RobotRuntimeVelocityDriveBlueprint;
import materia.toolpath.motion.SpindleDriveBinding;

/** Nominal command conversion is independent of physical belt stretch and measured spindle feedback. */
class SpindleDriveTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function near(actual:Float, expected:Float, label:String):Void
    check(Math.abs(actual - expected) < 1e-9 * Math.max(1, Math.abs(expected)), label + ': $actual != $expected');
  static function reject(action:() -> Void, label:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, label);
  }
  static function blueprint(joint:Int, scale:Float):RobotRuntimeBlueprint {
    final result = RobotRuntimeBlueprint(0, 4, 1);
    result.velocityDrives.push(RobotRuntimeVelocityDriveBlueprint(joint, "spindle.speed", "spindle.direction",
      scale, 10, 1000));
    return result;
  }
  public static function main():Int {
    run();
    return 0;
  }
  public static function run():Void {
    checks = 0;
    final rpm = 2 * Math.PI / 60;
    final direct = SpindleDriveBinding.resolve(blueprint(0, rpm), 0);
    check(direct.name == "spindle", "Drive channel name is preserved");
    near(direct.speed(600), 600, "Direct RPM drive");
    near(direct.direction(-1), -1, "Direct reverse direction");

    // The hobber declares motor = ratio * B, including a position offset that cannot affect velocity.
    final belt = blueprint(1, rpm);
    belt.couplings.push(RobotRuntimeJointCouplingBlueprint(0, 1, -3, 0.7));
    var spindle = SpindleDriveBinding.resolve(belt, 0);
    near(spindle.speed(600), 1800, "Motor follower is resolved back to the spindle through a reversed 3:1 belt");
    near(spindle.direction(1), -1, "Belt reverses commanded direction");
    near(spindle.direction(0), 0, "Off stays off");
    belt.couplings.push(RobotRuntimeJointCouplingBlueprint(1, 2, 2, -1.2));
    belt.velocityDrives.splice(0, 1);
    belt.velocityDrives.push(RobotRuntimeVelocityDriveBlueprint(2, "spindle.speed", "spindle.direction", 1, 10,
      1000));
    spindle = SpindleDriveBinding.resolve(belt, 0);
    near(spindle.speed(600), 60 * 2 * Math.PI, "Chained reduction respects a radian/second speed channel");
    near(spindle.direction(-1), 1, "Reverse spindle command through a reversing chain");
    checkLowering(spindle);
    SpindleEncoderTests.run();

    final forward = blueprint(0, rpm);
    forward.couplings.push(RobotRuntimeJointCouplingBlueprint(0, 1, 0.25, 0));
    near(SpindleDriveBinding.resolve(forward, 1).speed(600), 2400, "Motor leader drives spindle follower");
    reject(() -> {
      SpindleDriveBinding.resolve(forward, 3);
    }, "Unrelated drive cannot own a spindle");
    forward.velocityDrives.push(RobotRuntimeVelocityDriveBlueprint(1, "other.speed", "other.direction", rpm, 10,
      1000));
    reject(() -> {
      SpindleDriveBinding.resolve(forward, 1);
    }, "Two drives on the same mechanical coordinate are ambiguous");
    final empty = RobotRuntimeBlueprint(0, 4, 1);
    reject(() -> {
      SpindleDriveBinding.resolve(empty, 0);
    }, "Spindle requires a declared drive");
    final mixed = blueprint(2, rpm);
    mixed.couplings.push(RobotRuntimeJointCouplingBlueprint(0, 2, 1, 0));
    mixed.couplings.push(RobotRuntimeJointCouplingBlueprint(1, 2, 1, 0));
    reject(() -> {
      SpindleDriveBinding.resolve(mixed, 0);
    }, "A differential cannot identify spindle speed from one motor");
    final cycle = blueprint(0, rpm);
    cycle.couplings.push(RobotRuntimeJointCouplingBlueprint(0, 1, 1, 0));
    cycle.couplings.push(RobotRuntimeJointCouplingBlueprint(1, 0, 1, 0));
    reject(() -> {
      SpindleDriveBinding.resolve(cycle, 0);
    }, "Cyclic mechanical relations are rejected");
    final named = RobotRuntimeBlueprint(0, 1, 1);
    named.velocityDrives.push(RobotRuntimeVelocityDriveBlueprint(0, "spindle.speed", "other.direction", rpm, 10,
      1000));
    reject(() -> {
      SpindleDriveBinding.resolve(named, 0);
    }, "Speed and direction keep the shared-name rule");
    println('Spindle drive: $checks checks passed');
  }

  static function checkLowering(spindle:SpindleDriveBinding):Void {
    final binding = materia.toolpath.motion.MachineBinding("axes", "X", "Y", "Z", 0.02,
      materia.toolpath.motion.ToolpathChannels("", spindle.name));
    binding.spindleDrive = spindle;
    final span = materia.toolpath.path.Provenance.cam(0, "belt-coupled spindle");
    final lowered = materia.toolpath.motion.ToolpathLowering(binding).lower([
      materia.toolpath.path.ToolpathOp.Spindle(Clockwise, 600, span),
      materia.toolpath.path.ToolpathOp.Dwell(0.01, span),
      materia.toolpath.path.ToolpathOp.Spindle(CounterClockwise, 300, span),
      materia.toolpath.path.ToolpathOp.Dwell(0.01, span),
      materia.toolpath.path.ToolpathOp.Spindle(Off, 0, span),
      materia.toolpath.path.ToolpathOp.End(span)
    ]);
    final program = lowered.program;
    if (program == null) throw "Spindle program was not lowered";
    final speeds:Array<Float> = [];
    final directions:Array<Float> = [];
    final waits:Array<String> = [];
    for (op in program.ops) {
      switch op {
        case SetOutput(channel, Analog(value)):
          if (channel == binding.channels.spindleSpeed) speeds.push(value);
          if (channel == binding.channels.spindleDirection) directions.push(value);
        case WaitInput(channel, _, _): waits.push(channel);
        case _:
      }
    }
    check(speeds.length == 3 && directions.length == 3, "Lowering emits start, reverse and stop commands");
    near(speeds[0], 120 * Math.PI, "Start command includes chained reduction and radian/second units");
    near(speeds[1], 60 * Math.PI, "Running spindle speed change uses the same conversion");
    near(speeds[2], 0, "Stop speed remains zero");
    check(directions[0] == -1 && directions[1] == 1 && directions[2] == 0,
      "Lowered start, reverse and stop directions include mechanical sign");
    check(waits.length == 1 && waits[0] == "spindle.at_speed", "Start waits on the declared spindle at-speed channel");
  }
}
