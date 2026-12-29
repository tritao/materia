package materia.machine.motion;

import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

/** The motion package's component recipes. */
class MotionComponents {
  static function __init__():Void MachineKitComponents.registerBuiltinProvider("machinekit.motion", register);

  public static function register(registry:ComponentRegistry):Void {
    registry.include(TorqueMotor.recipeType());
    registry.include(AngularContactBearing.recipeType());
    registry.include(SpindleBearing.recipeType());
    registry.include(CrossedRollerBearing.recipeType());
    registry.include(RotaryEncoderRing.recipeType());
    registry.include(PlanetaryReducer.recipeType());
    registry.include(CableChain.recipeType());
    registry.include(CableChainFold.recipeType());
    registry.include(CableChainTrough.recipeType());
    registry.include(RoutedCableChain.recipeType());
    registry.include(BrakeServo.recipeType());

    registry.include(LinearBearing.recipeType());
    registry.include(PillowBlock.recipeType());
    registry.include(PurchasedRotaryPart.recipeType());
    registry.include(ScrewLinearModulePart.recipeType());
    registry.include(LinearRail.recipeType());
    registry.include(LinearRailBlock.recipeType());
    registry.include(SfuNut.familyRecipeType());
    registry.include(SfuDrawingScrew.drawingRecipeType());
    registry.include(SfsNut.familyRecipeType());
    registry.include(SfsDrawingScrew.drawingRecipeType());
    registry.include(DsgNutHousing.familyRecipeType());
    registry.include(NemaStepper.namedRecipeType());
    registry.include(NemaStepper.genericRecipeType());
    registry.include(ServoMotor.namedRecipeType());
    registry.include(AxisServoMotor.recipeType());
    registry.include(ShaftBrakePart.recipeType());
    registry.include(MotorDriver.recipeType());
    registry.include(Gearbox.recipeType());
    registry.include(FlangeBearingHousing.recipeType());
    registry.include(LeadScrew.recipeType());
    registry.include(BallScrew.ballRecipeType());
    registry.include(BallScrewRetainer.recipeType());
    registry.include(BallNut.ballRecipeType());
    registry.include(HzMotionDrawingScrew.recipeType());
    registry.include(ScrewSupportUnit.recipeType());
    registry.include(LeadScrewNut.recipeType());
    registry.include(NutBlock.recipeType());
    registry.include(DriveWheel.recipeType());
    registry.include(CasterWheel.recipeType());
    registry.include(SteppedShaft.recipeType());
    registry.include(ShaftCoupling.recipeType());
    registry.include(ShaftEncoder.recipeType());
    registry.include(LinearScale.recipeType());
    registry.include(LimitSwitch.recipeType());
    registry.include(ProximitySwitch.recipeType());
    registry.include(ErobActuatorPart.recipeType());
    registry.include(SealedScalePart.recipeType());
    registry.include(MotorMount.recipeType());
    registry.include(MotorAdapterPlate.recipeType());
  }

  public static function registry():ComponentRegistry {
    final result = ComponentRegistry();
    register(result);
    return result;
  }

  public static function registerDefault():Void register(MachineKitComponents.defaultRegistry());
}
