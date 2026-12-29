import materia.machine.testing.SupplierCadAvailability;
import materia.machine.component.Same;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.SteppedShaft;
import materia.machine.fluid.pneumatic.RoutedHose;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.component.PortInterface;
import materia.machine.component.Bom;
import materia.machine.standard.ParallelKey;
import materia.machine.component.Bom.BomItem;
import materia.machine.component.ComponentDetail.Envelope;
import materia.machine.component.ComponentDetail.Preview;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentParameterType.CatalogDesignation;
import materia.machine.component.ComponentParameterType.Choice;
import materia.machine.component.ComponentValues;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.material.MaterialLibrary;
import std.collections.ReadonlyArray;

/** Cross-recipe checks for identity, generated solids, tools, and BOM part numbers. */
private class UnregisteredCup extends SuctionCup {
  public function new() super(20, 10);
}

class RecipeContractTests {
  /** Whether `component`'s geometry can be built here: a ZPP vise member is its supplier's STEP, which a checkout may lack. */
  static function hasCad(type:ComponentType, component:MachineComponent):Bool
    return !(component is materia.machine.milling.ZppComponent)
      || SupplierCadAvailability.hasZpp(["CV15075", "TS52-108", "ps16f", "AR155_I", "TS96-155", "ps20f"],
      'RecipeContractTests (${type.id})');

  public static function run():Void {
    check(UnregisteredCup().componentType() == null, "Unregistered cup subclass must remain code-only");
    final hoseBom = Bom();
    hoseBom.addComponent(RoutedHose("STOCK-L100", [Vector(), Vector(0, 0, 100)], 4, 2, 0.011));
    hoseBom.addComponent(RoutedHose("STOCK-L100",
      [Vector(), Vector(50, 0, 0), Vector(50, 50, 0)],
      4,
      2,
      0.011));
    check(hoseBom.lines().length == 1 && hoseBom.lines()[0].quantity == 2,
      "Equal-length hose routes must share one BOM line");
    final cupBom = Bom();
    cupBom.addComponent(SuctionCup(40, 18));
    cupBom.addComponent(SuctionCup(40, 18, null, null, PushIn(4)));
    check(cupBom.lines().length == 2, "Different cup fittings must have different BOM identities");
    checkRebuild(SuctionCup(40, 18, 900, 0.2, Thread("G1/8")));
    checkRebuild(SuctionCup.model("10.01.01.11401"));
    checkRebuild(VacuumGenerator(80, PushIn(4), Thread("G1/4")));
    checkRebuild(VacuumGenerator.model("10.02.01.00563"));
    // Only MachineKit's own recipes (plus extracted leaf domains): applications may register unclassified ones into the default registry.
    final builtIn = MachineKitComponents.standard();
    materia.machine.control.ControlComponents.register(builtIn);
    materia.machine.enclosure.cover.CoverComponents.register(builtIn);
    materia.machine.enclosure.EnclosureComponents.register(builtIn);
    materia.machine.extrusion.ExtrusionComponents.register(builtIn);
    materia.machine.foam.FoamComponents.register(builtIn);
    materia.machine.hmi.HmiComponents.register(builtIn);
    materia.machine.hobbing.HobbingComponents.register(builtIn);
    materia.machine.fluid.hydraulic.HydraulicComponents.register(builtIn);
    materia.machine.milling.MillingComponents.register(builtIn);
    materia.machine.hmi.pendant.PendantComponents.register(builtIn);
    materia.machine.fluid.pneumatic.PneumaticComponents.register(builtIn);
    materia.machine.pressbrake.PressBrakeComponents.register(builtIn);
    materia.machine.printing.PrintingComponents.register(builtIn);
    materia.machine.robotics.RoboticsComponents.register(builtIn);
    materia.machine.milling.routing.RoutingComponents.register(builtIn);
    materia.machine.tooling.ToolingComponents.register(builtIn);
    materia.machine.control.vision.VisionComponents.register(builtIn);
    materia.machine.control.ControlComponents.registerDefault();
    materia.machine.enclosure.cover.CoverComponents.registerDefault();
    materia.machine.enclosure.EnclosureComponents.registerDefault();
    materia.machine.extrusion.ExtrusionComponents.registerDefault();
    materia.machine.foam.FoamComponents.registerDefault();
    materia.machine.hmi.HmiComponents.registerDefault();
    materia.machine.hobbing.HobbingComponents.registerDefault();
    materia.machine.fluid.hydraulic.HydraulicComponents.registerDefault();
    materia.machine.milling.MillingComponents.registerDefault();
    materia.machine.hmi.pendant.PendantComponents.registerDefault();
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.pressbrake.PressBrakeComponents.registerDefault();
    materia.machine.printing.PrintingComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    materia.machine.milling.routing.RoutingComponents.registerDefault();
    materia.machine.structural.StructuralComponents.registerDefault();
    materia.machine.tooling.ToolingComponents.registerDefault();
    materia.machine.control.vision.VisionComponents.registerDefault();
    for (type in builtIn.all()) {
      check(builtIn.category(type.id) != null && builtIn.kind(type.id) != null,
        '${type.id}: built-in recipe has no catalogue category (ComponentClassification)');
    }
    // The preview is drawn inside the clearance envelope collision and layout checks use (COMPONENT_GEOMETRY_PLAN G2).
    for (type in builtIn.all()) {
      var component:MachineComponent;
      try component = type.create(fixtureValues(type)) catch (_:Exception) continue;
      if (!component.hasGeometry()) continue;
      if (!hasCad(type, component)) continue;
      final preview = component.geometry(Preview);
      final envelope = component.geometry(Envelope);
      final inner = preview.shape.bounds();
      final outer = envelope.shape.bounds();
      // A threaded part's envelope is its thread root, so its crests may enter a mating thread; a thread is
      // never deeper than its pitch (metric about 0.61 P, trapezoidal about 0.5 P plus clearance).
      var tolerance = 1e-3;
      for (thread in preview.shape.threadedFaces()) tolerance = Math.max(tolerance, thread.spec.pitch + 1e-3);
      preview.close();
      envelope.close();
      check(inner.get_min().get_x() >= outer.get_min().get_x() - tolerance && inner.get_min().get_y()
        >= outer.get_min().get_y() - tolerance && inner.get_min().get_z() >= outer.get_min().get_z() - tolerance
        && inner.get_max().get_x() <= outer.get_max().get_x() + tolerance && inner.get_max().get_y()
        <= outer.get_max().get_y() + tolerance && inner.get_max().get_z() <= outer.get_max().get_z() + tolerance,
        '${type.id}: preview extends outside its envelope');
    }
    for (type in MachineKitComponents.defaultRegistry().all()) {
      // A recipe with a required input and no fixture naming one has no part to check here.
      if (!type.hasDefaultPart() && !hasFixture(type)) continue;
      for (parameter in type.parameters()) {
        if (parameter.type is CatalogDesignation(index)) {
          for (designation in index.designations()) {
            final selection = type.create(fixtureValues(type).setToken(parameter.name, designation));
            check(selection.values().token(parameter.name) == designation,
              '${type.id}: ${parameter.name} lost catalog entry $designation');
            check(type.create(selection.values()).values().token(parameter.name) == designation,
              '${type.id}: ${parameter.name} changed catalog entry $designation on rebuild');
          }
        }
      }
      final seenValues:Map<String, Bool> = [];
      final partNumbers:Map<String, String> = [];
      for (values in cases(type)) {
        var component:MachineComponent;
        try component =
          type.create(values) catch (error:Exception) throw '${type.id} cannot build ${type.key(values)}: $error';
        final key = type.key(component.values());
        if (seenValues.exists(key)) continue;
        seenValues.set(key, true);

        final rebuilt = type.create(component.values());
        check(type.key(rebuilt.values()) == key, '${type.id}: values changed after rebuild');
        check(rebuilt.designation == component.designation,
          '${type.id}: designation changed after rebuild (${component.designation} -> ${rebuilt.designation})');
        check(sameBom(component.bom, rebuilt.bom), '${type.id}: BOM changed after rebuild');
        check(Same.connectors(component.connectors(), rebuilt.connectors()),
          '${type.id}: connectors changed after rebuild');
        check(Same.ports(component.ports(), rebuilt.ports()), '${type.id}: ports changed after rebuild');
        check(Same.strings(facetWords(component), facetWords(rebuilt)), '${type.id}: facets changed after rebuild');

        final partNumber = component.bom.partNumber;
        final prior = partNumbers.get(partNumber);
        if (prior != null && prior != key) throw '${type.id}: part number "$partNumber" aliases different values';
        partNumbers.set(partNumber, key);

        if (!hasCad(type, component)) continue;
        // Every recipe produces one solid Envelope; purchased supplier models keep their shipped solids in Preview.
        checkSolid(component.geometry(Envelope), '${type.id} $key Envelope');
        if (component.geometryFidelity() == materia.machine.component.GeometryFidelity.Supplier)
          checkValid(component.geometry(Preview), '${type.id} $key Preview');
        else checkSolid(component.geometry(Preview), '${type.id} $key Preview');
        for (tool in component.toolSpecs()) {
          checkValid(component.tool(tool.name, tool.defaults()),
            '${type.id} $key tool "${tool.name}"');
        }
      }

      final baseline = type.create(fixtureValues(type));
      var materialOptions:ReadonlyArray<String> = type.materialEditable ? MaterialLibrary.specs() : [];
      for (parameter in type.parameters()) {
        if (parameter.name == "material") {
          materialOptions = switch parameter.type {
            case Choice(options):
              options;
            default:
              materialOptions;
          };
        }
      }
      for (material in materialOptions) {
        if (material == baseline.materialSpec()) continue;
        final variant = type.create(baseline.values().copy().setToken("material", material));
        check(variant.materialSpec() == material, '${type.id}: material input was ignored');
        final rebuilt = type.create(variant.values());
        check(rebuilt.materialSpec() == material && sameBom(variant.bom, rebuilt.bom),
          '${type.id}: material changed after rebuild');
        check(variant.bom.partNumber != baseline.bom.partNumber,
          '${type.id}: material variants alias the same part number');
      }
      checkRebuild(RoutedHose("TEST-ROUTE",
        [Vector(), Vector(0, 0, 100), Vector(100, 0, 100)],
        4,
        2,
        0.011));
      checkRebuild(RoutedHose.stock("10.07.09.00001", [Vector(), Vector(0, 0, 100), Vector(100, 0, 100)]));
      checkRebuild(ShaftCoupling(5, 8, null, null, [{z: 6, angle: 0}]));
      checkRebuild(SteppedShaft([{diameter: 8, length: 51.5}, {diameter: 6, length: 8.5}],
        [{name: "bearing", z: 10}],
        [{name: "key", z0: 52, key: ParallelKey.forShaft(6, 6)}],
        [{name: "ring", z0: 50, width: 1.2, diameter: 7.6}]));
      checkRebuild(SteppedShaft([{diameter: 12, length: 20}, {diameter: 8, length: 20}],
        null,
        null,
        null,
        {inputChamfer: 1, outputThread: {diameter: 6, pitch: 1, length: 5}}));
    }
  }

  static function checkRebuild(component:MachineComponent):Void {
    final type:ComponentType = component.type ?? throw Exception("Missing type");
    check(type != null, '${component.designation}: recipe is missing');
    final rebuilt = type.create(component.values());
    check(component.designation == rebuilt.designation, '${component.designation}: custom designation changed');
    check(Same.connectors(component.connectors(), rebuilt.connectors()),
      '${component.designation}: custom connectors changed');
    check(Same.ports(component.ports(), rebuilt.ports()), '${component.designation}: custom ports changed');
    check(Same.strings(facetWords(component), facetWords(rebuilt)),
      '${component.designation}: custom facets changed');
  }

  static function facetWords(component:MachineComponent):Array<String> return [for (facet in component.facets())
    facet.describe()];

  static function hasFixture(type:ComponentType):Bool return ComponentRecipeFixtures.hasFixture(type);

  static function fixtureValues(type:ComponentType):ComponentValues
    return ComponentRecipeFixtures.hasFixture(type) ? ComponentRecipeFixtures.values(type) : type.defaults();

  static function cases(type:ComponentType):Array<ComponentValues> {
    final result = [fixtureValues(type)];
    for (parameter in type.parameters()) {
      switch parameter.type {
        case CatalogDesignation(index):
          for (designation in index.designations()) {
            result.push(fixtureValues(type).setToken(parameter.name,
              designation));
          }
        case Choice(options) if (parameter.name == "servo"):
          // Servo selections are complete catalog configurations. Other choices can
          // depend on companion values, such as a thread's interface name and size.
          for (option in options) result.push(fixtureValues(type).setToken(parameter.name, option));
        default:
      }
    }
    return result;
  }

  static function sameBom(a:materia.machine.component.BomItem,
      b:materia.machine.component.BomItem):Bool return a.partNumber == b.partNumber && a.description == b.description
    && a.material == b.material && a.typeId == b.typeId && a.valuesKey == b.valuesKey && a.quantity == b.quantity;

  static function checkSolid(part:Part, label:String):Void {
    defer part.close();
    check(part.valid(), '$label: invalid shape');
    check(part.solidCount() == 1, '$label: expected one solid, got ${part.solidCount()}');
  }

  static function checkValid(part:Part, label:String):Void {
    defer part.close();
    check(part.valid(), '$label: invalid shape');
    check(part.solidCount() > 0, '$label: expected at least one solid');
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition) throw message;
  }
}
