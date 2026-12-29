package materia.machine.structural;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;

/** Shared mount recipes declare their classification beside their registration. */
class LinearMountComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.include(LinearMountSteel.recipeType());
    registry.include(LinearMountCleat.recipeType());
    registry.include(MountDrilledPlate.recipeType());
    registry.include(LinearMountReplication.recipeType());
    registry.classify("machinekit.structural.linear-mount-replication", "Precision mounts", ComponentKind.MachinePart);
    registry.include(LinearMountNutCassette.recipeType());
    registry.classify("machinekit.structural.linear-mount-nut-cassette", "Precision mounts", ComponentKind.MachinePart);
    registry.classify("machinekit.structural.linear-mount-cleat", "Precision mounts", ComponentKind.MachinePart);
    registry.classify("machinekit.structural.mount-drilled-plate", "Precision mounts", ComponentKind.MachinePart);
    registry.classify("machinekit.structural.linear-mount-steel", "Precision mounts", ComponentKind.MachinePart);
  }
}
