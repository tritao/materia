import materia.motion.testing.MotionKitTestSupport;

class ToolpathScenarioTests {
  public static function main():Void {
    final tests = ToolpathProcessTests();
    tests.testCncProgramBinding();
    tests.testPhysicalAssemblyCncBinding();
    tests.testVirtualCncProgram();
    println('Toolpath scenarios passed (${MotionKitTestSupport.assertions} assertions)');
  }
}
