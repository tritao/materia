/** The program suite: runs each group in the class that holds it. */
class ProgramTests {
  public function new() {}

  public function testRetimingErrorBudget():Void new CertifiedPathTests().testRetimingErrorBudget();

  public function testCertifiedPathContext():Void new CertifiedPathTests().testCertifiedPathContext();

  public function testProgramEndpointHoldResume():Void new ProgramPathControlTests().testProgramEndpointHoldResume();

  public function testProgramPathControl():Void new ProgramPathControlTests().testProgramPathControl();

  public function testProgramStartTolerances():Void new ProgramCompilerTests().testProgramStartTolerances();

  public function testRedundantArmPaths():Void new ExternalAxisProgramTests().testRedundantArmPaths();

  public function testExternalPathPosture():Void new ExternalAxisProgramTests().testExternalPathPosture();

  public function testCoordinatedExternalAxes():Void new ExternalAxisProgramTests().testCoordinatedExternalAxes();

  public function testProgramCompiler():Void new ProgramCompilerTests().testProgramCompiler();

  public function testProgramPlanner():Void new ProgramCompilerTests().testProgramPlanner();

  public function testCompiledManipulatorMotion():Void new ManipulatorMotionTests().testCompiledManipulatorMotion();

  public function testManipulatorMotion():Void new ManipulatorMotionTests().testManipulatorMotion();

  public function testSettleTimeout():Void new ManipulatorMotionTests().testSettleTimeout();

  public function testProcessRunVirtualArmRecovery():Void new ManipulatorMotionTests()
    .testProcessRunVirtualArmRecovery();

  public function testManipulatorSessionTransitions():Void new ManipulatorMotionTests()
    .testManipulatorSessionTransitions();

  public function testMotionProgramContracts():Void new ProgramCompilerTests().testMotionProgramContracts();
}
