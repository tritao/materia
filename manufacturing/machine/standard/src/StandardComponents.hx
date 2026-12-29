package materia.machine.standard;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

/** The standard package's component recipes. */
class StandardComponents {
  static function __init__():Void MachineKitComponents.registerBuiltinProvider("machinekit.standard", register);

  public static function register(registry:ComponentRegistry):Void {
    registry.include(DeepGrooveBearing.recipeType());
    registry.include(SocketHeadCapScrew.recipeType());
    registry.include(HexBolt.recipeType());
    registry.include(HexFlangeBolt.recipeType());
    registry.include(HexNut.recipeType());
    registry.include(FinePitchNut.recipeType());
    registry.include(FlatWasher.recipeType());
    registry.include(SocketSetScrew.recipeType());
    registry.include(ThreadedRod.recipeType());
    registry.include(ParallelKey.recipeType());
    registry.include(DowelPin.recipeType());
    registry.include(RetainingRing.recipeType());
    registry.include(ShaftCollar.recipeType());
    registry.include(Bushing.recipeType());
    registry.include(PanelHolePlug.recipeType());
    classify(registry);
  }

  public static function registry():ComponentRegistry {
    final result = ComponentRegistry();
    register(result);
    return result;
  }

  public static function registerDefault():Void register(MachineKitComponents.defaultRegistry());

  static function classify(registry:ComponentRegistry):Void {
    registry.classify("machinekit.standard.panel-hole-plug", "Covers", ComponentKind.Generic);
    registry.classify("machinekit.standard.socket-head-cap-screw", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.hex-bolt", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.hex-flange-bolt", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.hex-nut", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.fine-pitch-nut", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.flat-washer", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.socket-set-screw", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.threaded-rod", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.dowel-pin", "Fasteners", ComponentKind.Generic);
    registry.classify("machinekit.standard.deep-groove-bearing", "Bearings and bushings", ComponentKind.Generic);
    registry.classify("machinekit.standard.bushing", "Bearings and bushings", ComponentKind.Generic);
    registry.classify("machinekit.standard.shaft-collar", "Shaft retention", ComponentKind.Generic);
    registry.classify("machinekit.standard.retaining-ring", "Shaft retention", ComponentKind.Generic);
    registry.classify("machinekit.standard.parallel-key", "Shaft retention", ComponentKind.Generic);
  }
}
