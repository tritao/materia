package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineComponent;
import materia.machine.component.PortInterface;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import std.thread.Once;

typedef PushInFittingRow = {
  final maker:String;
  final designation:String;
  final label:String;
  final envelopeDiameterMm:Float;
  final envelopeLengthMm:Float;
  final tubeOdMm:Float;
  final thread:String;
  final massKg:Float;
}

/** A threaded push-in fitting from a maker's catalogue: thread to tube OD. Cylindrical envelope and centre/inertia
 * are approximations; the published weight is retained. */
class PushInFitting extends MachineComponent {
  static final table = Once<Catalog<PushInFittingRow>>();
  public final spec:PushInFittingRow;

  public static function catalog():Catalog<PushInFittingRow> {
    return table.get(() -> Catalog("push-in fitting",
      row -> row.designation,
      [{
        maker: "Schmalz",
        designation: "10.08.02.00203",
        label: "STV-GE G1/4-AG 4",
        envelopeDiameterMm: 8.6,
        envelopeLengthMm: 19.6,
        tubeOdMm: 4,
        thread: "G1/4-M",
        massKg: 0.015
      }],
      _ -> ({
        source: "https://www.schmalz.com/en-gb/products/vacuum-technology-for-automation-301607/vacuum-components-301608/filters-and-connections-308965/hoses-and-connections-309034/screw-in-push-fittings-309092/10.08.02.00203",
        standard: null,
        standardEdition: null,
        dimensionKind: Mixed,
        conformance: NominalEnvelope,
        verifiedFields: ["envelopeDiameterMm", "envelopeLengthMm", "tubeOdMm", "thread", "massKg"]
      })));
  }

  public function new(designation:String) {
    final row = catalog().get(designation);
    super(row.designation, '${row.maker} ${row.label} vacuum fitting', "brass");
    this.spec = row;
    if (isExactly(PushInFitting)) {
      addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
        .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed")
        .setToken("source", catalog().metadata(designation).source)));
    }
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "hose", kind: Vacuum, role: Consumer, iface: PushIn(row.tubeOdMm), required: true});
    addPort({name: "thread", kind: Vacuum, role: Supply, iface: Thread(row.thread), required: false});
    addBridge("hose", "thread");
    final r = row.envelopeDiameterMm / 2;
    final h = row.envelopeLengthMm;
    final m = row.massKg;
    final transverse = m * (3 * r * r + h * h) / 12;
    declareMass(m, Vector(0, 0, -h / 2), InertiaTensor(transverse, 0, 0, transverse, 0, m * r * r / 2));
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.pneumatic.push-in-fitting",
      [ComponentRecipeSupport.catalog("designation", PushInFitting.catalog(), "10.08.02.00203")],
      v -> PushInFitting(v.token("designation")),
      true).procured(v -> {
        final row = catalog().get(v.token("designation"));
        return Buy(row.maker, row.designation, null);
      }));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(PushInFitting) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setToken("designation",
    spec.designation).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return b.label(b.cylinderZ(spec.envelopeDiameterMm / 2, -spec.envelopeLengthMm, 0), "Envelope");
  }
}
