package machinekit.component;

/** MachineKit's built-in component recipes, registered package by package. */
class MachineKitComponents {
  static final shared = new machinekit.cache.Once<ComponentRegistry>();

  /** A new registry holding only the built-in recipes. */
  public static function standard():ComponentRegistry {
    var registry = new ComponentRegistry();
    machinekit.standard.StandardComponents.register(registry);
    machinekit.motion.MotionComponents.register(registry);
    machinekit.transmission.TransmissionComponents.register(registry);
    machinekit.robotics.RoboticsComponents.register(registry);
    machinekit.pneumatic.PneumaticComponents.register(registry);
    registry.register(machinekit.fluid.FluidCylinderRod.recipeType());
    registry.register(machinekit.fluid.FluidManifold.recipeType());
    machinekit.hydraulic.HydraulicComponents.register(registry);
    machinekit.milling.MillingComponents.register(registry);
    registry.register(machinekit.cover.WayCoverSection.recipeType());
    registry.register(machinekit.cover.WayCoverMount.recipeType());
    registry.register(machinekit.enclosure.EnclosurePanel.recipeType());
    registry.register(machinekit.enclosure.EnclosureCutPanel.cutRecipeType());
    registry.register(machinekit.enclosure.TrayClamp.recipeType());
    machinekit.hobbing.HobbingComponents.register(registry);
    machinekit.pressbrake.PressBrakeComponents.register(registry);
    machinekit.printing.PrintingComponents.register(registry);
    machinekit.foam.FoamComponents.register(registry);
    machinekit.power.PowerComponents.register(registry);
    machinekit.assembly.AssemblyComponents.register(registry);
    machinekit.control.ControlComponents.register(registry);
    machinekit.vision.VisionComponents.register(registry);
    machinekit.hmi.HmiComponents.register(registry);
    registry.register(machinekit.pendant.PendantCasePlate.recipeType());
    registry.register(machinekit.structural.LevelingFoot.recipeType());
    machinekit.routing.RoutingComponents.register(registry);
    registry.register(machinekit.power.Vfd.recipeType());
    registry.register(machinekit.power.BrakeResistor.recipeType());
    registry.register(machinekit.power.Contactor.recipeType());
    registry.register(machinekit.power.CircuitBreaker.recipeType());
    registry.register(machinekit.structural.RectTubeMember.recipeType());
    registry.register(machinekit.extrusion.ExtrusionMember.recipeType());
    registry.register(machinekit.extrusion.ExtrusionAccessory.nutType());
    registry.register(machinekit.extrusion.ExtrusionAccessory.bracketType());
    registry.register(machinekit.extrusion.ExtrusionAccessory.capType());
    registry.register(machinekit.structural.BlockBracket.recipeType());
    registry.register(machinekit.structural.ProfileMember.tslotRecipeType());
    registry.register(machinekit.structural.ProfileMember.drawingRecipeType());
    registry.register(machinekit.structural.SlideInSlotNut.recipeType());
    registry.register(machinekit.structural.MineralCasting.recipeType());
    registry.register(machinekit.structural.CastInsert.recipeType());
    machinekit.structural.LinearMountComponents.register(registry);
    registry.register(machinekit.tooling.ToolingPanel.recipeType());
    registry.register(machinekit.tooling.ToolingSourceCasting.recipeType());
    registry.register(machinekit.tooling.ToolingPin.recipeType());
    registry.register(machinekit.standard.SocketSetScrew.recipeType());
    registry.register(machinekit.tooling.ToolingBlock.recipeType());
    registry.register(machinekit.tooling.ToolingVolume.recipeType());
    ComponentClassification.apply(registry);
    return registry;
  }

  /**
	 * The registry saved assemblies load through unless the caller passes one: the built-ins plus
	 * whatever an application registers into it before loading.
	 */
  public static function defaultRegistry():ComponentRegistry {
    return shared.get(() -> {
      var registry = standard();
      ComponentRegistry.setFallback(registry);
      return registry;
    });
  }
}
