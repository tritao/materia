/** The kinematics suite: runs each group in the class that holds it. */
class KinematicsTests {
  public function new() {}

  public function testSharedGroupAcrossThreads():Void KinematicsContractTests().testSharedGroupAcrossThreads();

  public function testKinematicsContract():Void KinematicsContractTests().testKinematicsContract();

  public function testExternalOpwIk():Void ExternalIkTests().testExternalOpwIk();

  public function testExternalStopCounterCell():Void ExternalAxisAdmissionTests.run();

  public function testExternalUrIk():Void ExternalIkTests().testExternalUrIk();

  public function testNumericBranchFallback():Void ExternalIkTests().testNumericBranchFallback();

  public function testCandidateProblem():Void CandidateProblemTests().testCandidateProblem();

  public function testOrientationDifferential():Void KinematicsContractTests().testOrientationDifferential();

  public function testRedundancySpline():Void CandidateProblemTests().testRedundancySpline();

  public function testOrientationLattice():Void CandidateProblemTests().testOrientationLattice();

  public function testCartesianAnalyticIk():Void CartesianAnalyticIkTests().testCartesianAnalyticIk();

  public function testEaikKinematics():Void EaikKinematicsTests().testEaikKinematics();

  public function testManipulatorServo():Void ManipulatorServoTests().testManipulatorServo();

  public function testServoPlans():Void ManipulatorServoTests().testServoPlans();

  public function testServoSession():Void ManipulatorServoTests().testServoSession();

  public function testTransmissionDerivedAxisMapping():Void KinematicsContractTests()
    .testTransmissionDerivedAxisMapping();

  public function testAxisKinematics():Void KinematicsContractTests().testAxisKinematics();

  public function testDualMotorAxisRunsThroughSimulation():Void KinematicsContractTests()
    .testDualMotorAxisRunsThroughSimulation();
}
