import motionkit.testing.MotionKitTestSupport;

class ToolpathScenarioTests {
  public static function main():Void {
    var tests = new ToolpathProcessTests();
    tests.testCncProgramBinding();
    tests.testPhysicalAssemblyCncBinding();
    tests.testVirtualCncProgram();
    println('Toolpath scenarios passed (${MotionKitTestSupport.assertions} assertions)');
  }
}
