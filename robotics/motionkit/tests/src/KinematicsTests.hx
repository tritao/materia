/** The kinematics suite: runs each group in the class that holds it. */
class KinematicsTests {
  public function new() {}

  public function testSharedGroupAcrossThreads():Void new KinematicsContractTests().testSharedGroupAcrossThreads();

  public function testKinematicsContract():Void new KinematicsContractTests().testKinematicsContract();

  public function testExternalOpwIk():Void new ExternalIkTests().testExternalOpwIk();

  public function testExternalStopCounterCell():Void ExternalAxisAdmissionTests.run();

  public function testExternalUrIk():Void new ExternalIkTests().testExternalUrIk();

  public function testNumericBranchFallback():Void new ExternalIkTests().testNumericBranchFallback();

  public function testCandidateProblem():Void new CandidateProblemTests().testCandidateProblem();

  public function testOrientationDifferential():Void new KinematicsContractTests().testOrientationDifferential();

  public function testRedundancySpline():Void new CandidateProblemTests().testRedundancySpline();

  public function testOrientationLattice():Void new CandidateProblemTests().testOrientationLattice();

  public function testCartesianAnalyticIk():Void new CartesianAnalyticIkTests().testCartesianAnalyticIk();

  public function testEaikKinematics():Void new EaikKinematicsTests().testEaikKinematics();

  public function testManipulatorServo():Void new ManipulatorServoTests().testManipulatorServo();

  public function testServoPlans():Void new ManipulatorServoTests().testServoPlans();

  public function testServoSession():Void new ManipulatorServoTests().testServoSession();

  public function testTransmissionDerivedAxisMapping():Void new KinematicsContractTests()
    .testTransmissionDerivedAxisMapping();

  public function testAxisKinematics():Void new KinematicsContractTests().testAxisKinematics();

  public function testDualMotorAxisRunsThroughSimulation():Void new KinematicsContractTests()
    .testDualMotorAxisRunsThroughSimulation();
}
