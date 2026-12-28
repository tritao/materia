package machinekit.motion;

import cadkit.modeling.Part;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

typedef ProximitySwitchSpec = {
  var designation:String;
  var diameter:Float;
  var length:Float;
  var sensingDistance:Float;
  var hysteresis:Float;
  var repeatability:Float;
}

/** Assumed generic M8/M12 inductive sensor envelope, with an explicit sensing gap. */
class ProximitySwitch extends MachineComponent implements SwitchPart {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<ProximitySwitchSpec>>();
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final spec:ProximitySwitchSpec;

  public static function catalog():Catalog<ProximitySwitchSpec> {
    return table.get(() -> Catalog("assumed inductive switch",
      s -> s.designation,
      [
        {
          designation: "GENERIC-INDUCTIVE-M8",
          diameter: 8.0,
          length: 30.0,
          sensingDistance: 2.0,
          hysteresis: 0.2,
          repeatability: 0.02
        },
        {
          designation: "GENERIC-INDUCTIVE-M12",
          diameter: 12.0,
          length: 40.0,
          sensingDistance: 4.0,
          hysteresis: 0.4,
          repeatability: 0.04
        }
      ],
      _ -> ({
        source: "Authored generic sensor design assumptions; no vendor verification",
        standard: null,
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: GenericApproximation,
        verifiedFields: []
      })));
  }

  public function new(designation:String = "GENERIC-INDUCTIVE-M8") {
    final row = catalog().get(designation);
    super(designation, "Assumed generic inductive proximity switch", "steel");
    spec = row;
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("face", Face, AssemblyFrames.axial(0, 0, row.length));
    addConnector("trip", Face, AssemblyFrames.axial(0, 0, row.length + row.sensingDistance));
    addPort({name: "signal", kind: Signal, role: Supply, iface: Unspecified, required: false});
    addPort({name: "power", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
  }
  public function tripConnector():String return "trip";
  public function switchHysteresis():Float return spec.hysteresis;
  public function switchRepeatability():Float return spec.repeatability;
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.proximity-switch",
      [ComponentRecipeSupport.catalog("designation", catalog(), "GENERIC-INDUCTIVE-M8")],
      v -> ProximitySwitch(v.token("designation"))).numbered(v -> v.token("designation").startsWith("GENERIC-")
      ? "SWITCH-ASSUMED-" + v.token("designation").removePrefix("GENERIC-") : v.token("designation"))
      .procured(_ -> Buy(null, null, null)).requiring(v -> {
        final row = catalog().get(v.token("designation"));
        return [
          machinekit.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null, row.diameter),
          machinekit.component.Procurement.ProcurementCodec.requirement("sensingDistance", "mm", row.sensingDistance),
          machinekit.component.Procurement.ProcurementCodec.requirement("hysteresis", "mm", null, row.hysteresis),
          machinekit.component.Procurement.ProcurementCodec.requirement("repeatability", "mm", null, row.repeatability)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return isExactly(ProximitySwitch) ? recipeType() : null;
  override public function values():ComponentValues return ComponentValues().setToken("designation",
    designation).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  /**
   * The envelope is the barrel's cylinder. The preview has a connector end at the mount (z = 0), a fine-pitch
   * metric threaded barrel (a cosmetic thread, M8x1 or M12x1) and the sensing cap at the face (z = length).
   * Turned: the connector plug and collar, the threaded barrel and the sensing face; the envelope is the barrel's cylinder.
   */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final d = spec.diameter;
    final l = spec.length;
    final connector = l * 0.22;
    final cap = l * 0.08;
    if (detail == Envelope) return machinekit.motion.RingParts.annulus(b, d, 0, l);
    final turned = cadkit.parametric.recording.Outline(0, 0).line(d * 0.4, 0).line(d * 0.4,
      connector * 0.6).line(d * 0.46, connector * 0.6)
      .line(d * 0.46, connector).line(d / 2, connector).to("barrel", d / 2, l - cap).line(d * 0.45,
      l - cap).line(d * 0.45, l).line(0, l).close().turned(b);
    return b.label(b.thread(b.label(turned, "Body"),
      cadkit.parametric.recording.DocumentBuilder.sweptFace(turned, "barrel"),
      machinekit.standard.FastenerThreads.metric(d, 1), cadkit.threads.ThreadedFace.ThreadStart.AxisMinimum,
      l - cap - connector), "Barrel thread");
  }
  override public function massGeometry():Null<Part>
    return machinekit.component.PartRecordings.evaluate(b -> machinekit.motion.RingParts.annulus(b, spec.diameter, 0,
      spec.length));
}
