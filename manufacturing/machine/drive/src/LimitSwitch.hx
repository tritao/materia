package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Assumed generic roller micro-switch; catalog dimensions are not vendor claims. */
typedef LimitSwitchSpec = {
  final designation:String;
  final width:Float;
  final height:Float;
  final depth:Float;
  final rollerDiameter:Float;
  final pretravel:Float;
  final hysteresis:Float;
  final repeatability:Float;
}

/** Housing, lever and roller envelope. Local +Z is the approaching trigger direction. */
class LimitSwitch extends MachineComponent implements SwitchPart {
  static final table = Once<Catalog<LimitSwitchSpec>>();
  static final recipe = Once<ComponentType>();
  public final spec:LimitSwitchSpec;

  public static function catalog():Catalog<LimitSwitchSpec> {
    return table.get(() -> Catalog("assumed roller switch",
      s -> s.designation,
      [{
        designation: "GENERIC-ROLLER-MICROSWITCH",
        width: 20.0,
        height: 10.0,
        depth: 8.0,
        rollerDiameter: 4.0,
        pretravel: 1.0,
        hysteresis: 0.2,
        repeatability: 0.02
      }],
      _ -> ({
        source: "Authored generic switch design assumptions; no vendor verification",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "GENERIC-ROLLER-MICROSWITCH") {
    final row = catalog().get(designation);
    super(designation, "Assumed generic roller micro-switch", "plastic");
    spec = row;
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("trip", Face,
      AssemblyFrames.axial(row.width * 0.4, 0, row.depth + row.rollerDiameter - row.pretravel));
    addPort({name: "signal", kind: Signal, role: Supply, iface: Unspecified, required: false});
  }

  public function tripConnector():String return "trip";
  public function switchHysteresis():Float return spec.hysteresis;
  public function switchRepeatability():Float return spec.repeatability;

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.limit-switch",
      [ComponentRecipeSupport.catalog("designation", catalog(), "GENERIC-ROLLER-MICROSWITCH")],
      v -> LimitSwitch(v.token("designation"))).numbered(v -> v.token("designation").startsWith("GENERIC-")
      ? "SWITCH-ASSUMED-" + v.token("designation").removePrefix("GENERIC-") : v.token("designation"))
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          materia.machine.component.Procurement.ProcurementCodec.choice("actuator", "roller"),
          materia.machine.component.Procurement.ProcurementCodec.requirement("pretravel", "mm", null, row.pretravel),
          materia.machine.component.Procurement.ProcurementCodec.requirement("hysteresis", "mm", null, row.hysteresis),
          materia.machine.component.Procurement.ProcurementCodec.requirement("repeatability", "mm", null,
            row.repeatability)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(LimitSwitch) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;

  /** The housing with its two mounting holes through the depth, the lever and the roller on its end. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final w = spec.width;
    final h = spec.height;
    final depth = spec.depth;
    final r = spec.rollerDiameter / 2;
    var body:materia.cad.parametric.Feature = b.label(b.boxBetween(-w / 2, w / 2, -h / 2, h / 2, 0, depth), "Housing");
    if (detail != Envelope) {
      body = b.label(b.holes(body, materia.machine.component.MountingHoles.clearance([
        {x: -6.0, y: 0.0},
        {x: 6.0, y: 0.0}
      ], 2.4,
        depth, "mount")), "Mounting holes");
    }
    // The lever ends at the roller axle rather than crossing its full diameter.
    return b.label(b.unionAll([
      body,
      b.boxBetween(-w / 2, w * 0.4, -1.5, 1.5, depth - 0.5, depth + 1),
      b.cylinderAlong(Vector(w * 0.4, 0, depth + r), Vector.Y(), r, -3, 3)
    ]), "Lever and roller");
  }
}
