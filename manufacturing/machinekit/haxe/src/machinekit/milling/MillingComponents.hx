package machinekit.milling;

import machinekit.component.ComponentRegistry;

/** The milling package's component recipes. */
class MillingComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.register(MillPanel.recipeType());
    registry.register(FixtureBlock.recipeType());
    registry.register(Rke92VisePart.recipeType());
    registry.register(ZppComponent.recipeType());
    registry.register(MillIndexerPart.recipeType());
    registry.register(MillDirectSpindlePart.recipeType());
    registry.register(MillSpindleServo.recipeType());
    registry.register(MillTurretPart.recipeType());
    registry.register(MillZMotorChair.recipeType());
    registry.register(MillZCounterbalance.recipeType());
    registry.register(MillXDriveBracket.recipeType());
    registry.register(MillFixtureAdapter.recipeType());
    registry.register(MillMotorCover.recipeType());
    registry.register(MillDriveHatch.recipeType());
    registry.register(MillYNutMount.recipeType());
    registry.register(MillBeltMotorPlate.recipeType());
    registry.register(MillSupportTray.recipeType());
    registry.register(MillCasting.recipeType());
    registry.register(MillCoverOutrigger.recipeType());
    registry.register(MillCrossSaddle.recipeType());
    registry.register(MillCrossTable.recipeType());
    registry.register(MillBallNutBracket.recipeType());
    registry.register(MillScrewPedestal.recipeType());
    registry.register(MillYDriveSeat.recipeType());
    registry.register(MillServoMount.recipeType());
    registry.register(MillZCarriage.recipeType());
    registry.register(MillZHead.recipeType());
    registry.register(MillZBearingPlate.recipeType());
    registry.register(MillZDriveAdapter.recipeType());
    registry.register(MillZMotorStand.recipeType());
    registry.register(MillZCouplingGuard.recipeType());
    registry.register(FlatEndMill.recipeType());
    registry.register(Bt30Cartridge.recipeType());
    registry.register(Bt30SpindleMotor.recipeType());
    registry.register(MillPowerDrawbarPart.recipeType());
    registry.register(MillSpindleDrivePart.recipeType());
    registry.register(MillSpindleDrivePart.recipeType("guard"));
    registry.register(SpindleCartridge.recipeType());
    registry.register(SpindleCartridge.Er20Holder.recipeType());
    registry.register(SpindleMotor.recipeType());
  }
}
