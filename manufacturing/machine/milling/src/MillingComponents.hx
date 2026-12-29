package materia.machine.milling;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The milling package's component recipes and catalogue classification. */
class MillingComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, MillCasting.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, MillCrossSaddle.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, MillCrossTable.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, MillZHead.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, MillZCarriage.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, MillPanel.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, MillSupportTray.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, Rke92VisePart.recipeType(), "Structure", ComponentKind.Reference);
    add(registry, ZppComponent.recipeType(), "Structure", ComponentKind.Supplier);
    add(registry, SpindleCartridge.recipeType(), "Spindle", ComponentKind.MachinePart);
    add(registry, SpindleMotor.recipeType(), "Spindle", ComponentKind.MachinePart);
    add(registry, Bt30Cartridge.recipeType(), "Spindle", ComponentKind.Reference);
    add(registry, Bt30SpindleMotor.recipeType(), "Spindle", ComponentKind.Reference);
    add(registry, MillSpindleDrivePart.recipeType(), "Spindle", ComponentKind.Reference);
    add(registry, MillSpindleDrivePart.recipeType("guard"), "Spindle", ComponentKind.Reference);
    add(registry, MillPowerDrawbarPart.recipeType(), "Spindle", ComponentKind.Reference);
    add(registry, MillDirectSpindlePart.recipeType(), "Spindle", ComponentKind.Reference);
    add(registry, MillSpindleServo.recipeType(), "Spindle", ComponentKind.Reference);
    add(registry, MillBallNutBracket.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillBeltMotorPlate.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillXDriveBracket.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillZMotorChair.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillZCounterbalance.recipeType(), "Drives and mounts", ComponentKind.Reference);
    add(registry, MillIndexerPart.recipeType(), "Rotary table", ComponentKind.Reference);
    add(registry, MillTurretPart.recipeType(), "Tool changers", ComponentKind.MachinePart);
    add(registry, MillYDriveSeat.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillScrewPedestal.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillServoMount.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillYNutMount.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillZBearingPlate.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillZDriveAdapter.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillZMotorStand.recipeType(), "Drives and mounts", ComponentKind.MachinePart);
    add(registry, MillDriveHatch.recipeType(), "Guards and covers", ComponentKind.MachinePart);
    add(registry, MillCoverOutrigger.recipeType(), "Guards and covers", ComponentKind.MachinePart);
    add(registry, MillMotorCover.recipeType(), "Guards and covers", ComponentKind.MachinePart);
    add(registry, MillZCouplingGuard.recipeType(), "Guards and covers", ComponentKind.MachinePart);
    add(registry, SpindleCartridge.Er20Holder.recipeType(), "Tooling and workholding", ComponentKind.Generic);
    add(registry, FlatEndMill.recipeType(), "Tooling and workholding", ComponentKind.Generic);
    add(registry, MillFixtureAdapter.recipeType(), "Tooling and workholding", ComponentKind.MachinePart);
    add(registry, FixtureBlock.recipeType(), "Tooling and workholding", ComponentKind.MachinePart);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all milling recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all milling recipes are registered in `MachineKitComponents.defaultRegistry()`. */
  public static function registerDefault():ComponentRegistry {
    final result = MachineKitComponents.defaultRegistry();
    register(result);
    return result;
  }

  static function add(registry:ComponentRegistry, type:ComponentType, category:String, kind:ComponentKind):Void {
    registry.include(type);
    registry.classify(type.id, category, kind);
  }
}
