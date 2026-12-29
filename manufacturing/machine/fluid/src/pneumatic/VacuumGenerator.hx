package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.catalog.Catalog;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.PortInterface;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import std.thread.Once;

/** A maker's ejector: its box envelope (silencer included), mass and published performance. */
typedef VacuumGeneratorRow = {
  final maker:String;
  final designation:String;
  final label:String;
  final widthMm:Float;
  final heightMm:Float;
  final envelopeLengthMm:Float;
  final massKg:Float;
  final degreeOfEvacuationPercent:Float;
  final optimalAirPressureBar:Float;
  final suctionRateLMin:Float;
  final airConsumptionLMin:Float;
}

/**
 * An ejector converting compressed air to vacuum: a catalogue product (`model`, its maker's row; an evacuation
 * rating of 85 % becomes 85 kPa against a conservative 100 kPa ambient) or a custom generator.
 */
class VacuumGenerator extends MachineComponent {
  public static inline final CUSTOM = "custom";
  static final table = Once<Catalog<VacuumGeneratorRow>>();

  public static function catalog():Catalog<VacuumGeneratorRow> {
    return table.get(() -> Catalog("vacuum generator",
      row -> row.designation,
      [{
        maker: "Schmalz",
        designation: "10.02.01.00563",
        label: "SBP 05 S01 SDA",
        widthMm: 10,
        heightMm: 28,
        envelopeLengthMm: 71,
        massKg: 0.0075,
        degreeOfEvacuationPercent: 85,
        optimalAirPressureBar: 4.5,
        suctionRateLMin: 8,
        airConsumptionLMin: 13.5
      }],
      _ -> ({
        source: "https://www.schmalz.com/en/vacuum-technology-for-automation/vacuum-components/vacuum-generators/basic-ejectors/basic-ejectors-sbp-307660/10.02.01.00563/",
        standard: null,
        standardEdition: null,
        dimensionKind: Mixed,
        conformance: NominalEnvelope,
        verifiedFields: [
          "widthMm",
          "heightMm",
          "envelopeLengthMm",
          "massKg",
          "degreeOfEvacuationPercent",
          "optimalAirPressureBar",
          "suctionRateLMin",
          "airConsumptionLMin"
        ]
      })));
  }

  /** The catalogue generator `designation`. */
  public static function model(designation:String):VacuumGenerator {
    final row = catalog().get(designation);
    return VacuumGenerator(row.degreeOfEvacuationPercent, PushIn(4), PushIn(4), row);
  }

  /** The catalogue row it is, or null for a custom generator. */
  public final row:Null<VacuumGeneratorRow>;
  /** Catalog maximum vacuum below ambient in kPa, not a guaranteed cup pressure. */
  public final ratedVacuumKpa:Null<Float>;

  public function new(?ratedVacuumKpa:Float,
      ?airInterface:PortInterface,
      ?vacuumInterface:PortInterface,
      ?row:VacuumGeneratorRow) {
    if (ratedVacuumKpa != null && (!Math.isFinite(ratedVacuumKpa) || ratedVacuumKpa <= 0
      || ratedVacuumKpa > 101.325)) {
      throw "Vacuum generator rating must be between 0 and 101.325 kPa";
    }
    final ratingId = ratedVacuumKpa == null ? "" : '-V${Dimension.format(ratedVacuumKpa)}';
    super(row?.designation ?? 'VACUUM-GENERATOR$ratingId',
      row == null ? "Generic pneumatic vacuum generator" : '${row.maker} ${row.label} ejector',
      "aluminium 6061",
      row == null);
    if (isExactly(VacuumGenerator)) {
      addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
        .setToken("ratingsBasis", row == null ? "Assumed" : "Catalog").setToken("errorsBasis", "Assumed")
        .setToken("source", row == null ? "" : catalog().metadata(row.designation).source)));
    }
    this.row = row;
    this.ratedVacuumKpa = ratedVacuumKpa;
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({
      name: "air",
      kind: Pneumatic,
      role: Consumer,
      iface: airInterface ?? PushIn(6),
      required: true
    });
    addPort({
      name: "vacuum",
      kind: Vacuum,
      role: Supply,
      iface: vacuumInterface ?? PushIn(6),
      required: false
    });
    addConversion("air", "vacuum");
    addFacet(VacuumActuatorFacet("air"));
    addFacet(VacuumSourceFacet(ratedVacuumKpa, "vacuum"));
    if (row != null) {
      setMaterial("plastic");
      final x = row.widthMm;
      final y = row.heightMm;
      final z = row.envelopeLengthMm;
      final m = row.massKg;
      declareMass(m,
        Vector(0, 0, z / 2),
        InertiaTensor(m * (y * y + z * z) / 12, 0, 0, m * (x * x + z * z) / 12, 0, m * (x * x + y * y) / 12));
    }
  }

  /** Its envelope box: width, depth and length along z from the mount. */
  function box():Array<Float> return row == null ? [18.0, 14, 30] : [row.widthMm, row.heightMm, row.envelopeLengthMm];

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType(
      "machinekit.pneumatic.vacuum-generator",
      [
        ComponentRecipeSupport.choice("model", [CUSTOM].concat(catalog().designations().copy()), CUSTOM),
        ComponentRecipeSupport.optionalScalar("ratedVacuumKpa")
      ].concat(ComponentRecipeSupport.interfaceParameters("airInterface"))
        .concat(ComponentRecipeSupport.interfaceParameters("vacuumInterface")),
      // A catalogue model's row sets every other input.
      v -> v.token("model") != CUSTOM
        ? model(v.token("model")) : VacuumGenerator(v.optionalNumber("ratedVacuumKpa"),
        ComponentRecipeSupport.interfaceFrom(v, "airInterface"),
        ComponentRecipeSupport.interfaceFrom(v, "vacuumInterface")),
      true
    ).procured(v -> {
      final model = v.token("model");
      if (model == CUSTOM) return Buy(null, null, null);
      final row = catalog().get(model);
      return Buy(row.maker, row.designation, null);
    }).requiring(v -> {
      if (v.token("model") != CUSTOM) return [];
      var terms = materia.machine.component.Procurement.ProcurementCodec.port("air",
        ComponentRecipeSupport.interfaceFrom(v, "airInterface"));
      terms = terms.concat(materia.machine.component.Procurement.ProcurementCodec.port("vacuum",
        ComponentRecipeSupport.interfaceFrom(v, "vacuumInterface")));
      final rating = v.optionalNumber("ratedVacuumKpa");
      if (rating != null) {
        terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("ratedVacuum", "kPa",
          rating));
      }
      return terms;
    }));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(VacuumGenerator) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues {
    final values = materia.machine.component.ComponentValues().set("ratedVacuumKpa",
      ratedVacuumKpa
      == null ? materia.machine.component.ComponentValue.Unset
      : materia.machine.component.ComponentValue.Number(ratedVacuumKpa)).setToken("model",
      row?.designation ?? CUSTOM);
    ComponentRecipeSupport.interfaceValues(values, "airInterface", port("air").iface);
    ComponentRecipeSupport.interfaceValues(values, "vacuumInterface", port("vacuum").iface);
    return values.setToken("material", materialSpec());
  }

  override public function hasGeometry():Bool return true;

  /** Venturi body with its ports and the silencer on top (`PneumaticBodies.vacuumGenerator`). The envelope box is also the mass model. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final size = box();
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, size[0], size[1],
      size[2]) : materia.machine.fluid.pneumatic.PneumaticBodies.vacuumGenerator(b, size[0], size[1], size[2]);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
