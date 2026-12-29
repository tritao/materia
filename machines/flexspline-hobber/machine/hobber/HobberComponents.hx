package hobber;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

/** Application recipes keep their stable catalogue IDs while living with the machine. */
class HobberComponents {
  public static function register(registry:ComponentRegistry):Void {
    materia.machine.enclosure.cover.CoverComponents.register(registry);
    materia.machine.enclosure.EnclosureComponents.register(registry);
    materia.machine.hobbing.HobbingComponents.register(registry);
    for (recipe in [
      HobberXCarriage.carriageType(),
      HobberDriveBar.barType(),
      HobberScaleSeat.seatType(),
      HobberZScaleArm.armType(),
      HobberCoolantPort.portType(),
      HobberChipTray.trayType(),
      HobberElectricalPanel.panelType(),
      HobberOutboardCarrier.carrierType(),
      HobberSpindleSeat.spindleSeatType(),
      HobberMotorCradle.cradleType(),
      HobberZSaddle.saddleType(),
      HobberCarriageRib.recipeType(),
      HobberChipCover.recipeType(),
      HobberYPart.recipeType(),
      HobberZBellowsPart.recipeType()
    ]) {
      if (!registry.has(recipe.id)) registry.register(recipe);
    }
    registry.classify(HobberXCarriage.carriageType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberDriveBar.barType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberScaleSeat.seatType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberZScaleArm.armType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberCoolantPort.portType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberChipTray.trayType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberElectricalPanel.panelType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberOutboardCarrier.carrierType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberSpindleSeat.spindleSeatType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberMotorCradle.cradleType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberZSaddle.saddleType().id, "Structure", ComponentKind.MachinePart);
    registry.classify(HobberChipCover.recipeType().id, "Covers", ComponentKind.MachinePart);
    registry.classify(HobberZBellowsPart.recipeType().id, "Covers and wipers", ComponentKind.Supplier);
  }
  public static function registry():ComponentRegistry {
    final registry = MachineKitComponents.standard();
    register(registry);
    return registry;
  }
  public static function install():Void register(MachineKitComponents.defaultRegistry());
}
