package archkit;

import componentkit.Blueprint;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import std.expression.Value;

/** Scoped registry factory and build facade for pure-data ADR-006 AEC component blueprints. */
class AecComponentRegistry {
  public static final WINDOW = WindowBlueprint.ID;
  public static final DOOR = DoorBlueprint.ID;
  public static final HVAC_UNIT = HvacUnitBlueprint.ID;
  public static final ELECTRICAL_CABINET = ElectricalCabinetBlueprint.ID;
  public static final SANITARY_FIXTURE = SanitaryFixtureBlueprint.ID;
  public static final KITCHEN_CABINET = KitchenCabinetBlueprint.ID;
  public static final SERVICE_FRAME = ServiceFrameBlueprint.ID;

  public static function ids():Array<String>
    return [WINDOW, DOOR, HVAC_UNIT, ELECTRICAL_CABINET, SANITARY_FIXTURE, KITCHEN_CABINET, SERVICE_FRAME];

  public static function descriptors():Array<ComponentDescriptor> return [
    WindowBlueprint.descriptor(),
    DoorBlueprint.descriptor(),
    HvacUnitBlueprint.descriptor(),
    ElectricalCabinetBlueprint.descriptor(),
    SanitaryFixtureBlueprint.descriptor(),
    KitchenCabinetBlueprint.descriptor(),
    ServiceFrameBlueprint.descriptor()
  ];

  /** Create a fresh scoped ComponentRegistry populated with all built-in AEC blueprints. */
  public static function create():ComponentRegistry {
    final registry = new ComponentRegistry();
    for (descriptor in descriptors()) {
      switch registry.register(descriptor) {
        case Ok():
        case Err(error): throw new Exception('Failed to register AEC component "${descriptor.id}": $error');
      }
    }
    return registry;
  }

  /** Resolve a canonical AEC component by ID (and optional version) and build its Blueprint. */
  public static function build(id:String, inputs:Map<String, Value>, ?hostInputs:Map<String, Value>,
      ?version:String):Result<Blueprint, String>
    return buildWith(create(), id, inputs, hostInputs, version);

  /** Resolve and build a component against an existing caller-owned ComponentRegistry. */
  public static function buildWith(registry:ComponentRegistry, id:String, inputs:Map<String, Value>,
      ?hostInputs:Map<String, Value>, ?version:String):Result<Blueprint, String> {
    final descriptor = try registry.resolve(id, version);
    return descriptor.build(inputs, hostInputs);
  }
}
