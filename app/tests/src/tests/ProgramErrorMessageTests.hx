package tests;
import projectkit.scene.ProgramErrorMessage;
class ProgramErrorMessageTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  public static function main():Void {
    final setup = ProgramErrorMessage.fromFailure("Workholding setup changed: joint opening");
    check(setup.title == "Check the workholding setup" && setup.recovery.contains("blank"),
      "vise setup failures explain how to recover");
    final failure = "Motion program op 4: path.timing.stream.step failed with MotionKit error -6";
    final timing = ProgramErrorMessage.fromFailure(failure);
    check(timing.title == "Could not plan the next move", "timing failure has an operator explanation");
    check(timing.recovery.contains("100%"), "timing failure suggests a concrete recovery");
    for (raw in [
      failure,
      "Clearance violation: tool / fixture",
      "unreachable pose",
      "Machine homing: timeout",
      "unexpected internal failure"
    ]) {
      final result = ProgramErrorMessage.fromFailure(raw);
      check(result.title != "" && result.recovery != "", "every failure has an explanation and recovery");
      check(!result.title.contains(raw) && !result.recovery.contains(raw),
        "raw diagnostics stay out of primary messages");
      check(!result.title.contains("-6") && !result.title.contains("op 4"),
        "internal codes stay out of primary messages");
    }
    check(ProgramErrorMessage.fromFailure("Clearance violation").recovery.contains("fixtures"),
      "clearance recovery identifies setup checks");
    println("Program error messages passed");
  }
}
