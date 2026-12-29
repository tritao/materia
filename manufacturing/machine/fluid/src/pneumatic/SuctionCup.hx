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

/** A maker's suction cup: published dimensions, mass, holding force at 60 kPa and vacuum thread. */
typedef SuctionCupRow = {
  final maker:String;
  final designation:String;
  final label:String;
  final nominalDiameterMm:Float;
  final envelopeDiameterMm:Float;
  final heightMm:Float;
  final massKg:Float;
  final theoreticalForceAt60KpaN:Float;
  final vacuumThread:String;
  final sourceUrl:String;
}

/**
 * A suction cup with a vacuum input and contact frame: a catalogue product (`model`, its maker's row: dimensions,
 * published mass, sealed area inferred from the maker's theoretical force at 60 kPa, not a measured guarantee) or
 * a custom cup from its dimensions.
 */
class SuctionCup extends MachineComponent {
  public static inline final CUSTOM = "custom";
  static final table = Once<Catalog<SuctionCupRow>>();

  public static function catalog():Catalog<SuctionCupRow> {
    return table.get(() -> Catalog("suction cup",
      row -> row.designation,
      [
        {
          maker: "Schmalz",
          designation: "10.01.01.11400",
          label: "SAF 30 NBR-45 G1/4-IG",
          nominalDiameterMm: 30,
          envelopeDiameterMm: 34,
          heightMm: 20,
          massKg: 0.01188,
          theoreticalForceAt60KpaN: 38,
          vacuumThread: "G1/4-F",
          sourceUrl: "https://www.schmalz.ru/en-ru/products/automation-743270/vacuum-grippers-746238/vacuum-suction-cups-301609/flat-suction-cups-round-301610/flat-suction-cups-saf-303827/10.01.01.11400"
        },
        {
          maker: "Schmalz",
          designation: "10.01.01.11401",
          label: "SAF 40 NBR-45 G1/4-IG",
          nominalDiameterMm: 40,
          envelopeDiameterMm: 46,
          heightMm: 22,
          massKg: 0.0136,
          theoreticalForceAt60KpaN: 69,
          vacuumThread: 'G1/4-F',
          sourceUrl: "https://www.schmalz.co.jp/en-jp/products/vacuum-technology-for-automation-301607/vacuum-components-301608/vacuum-suction-cups-301609/flat-suction-cups-round-301610/flat-suction-cups-saf-302308/10.01.01.11401"
        },
        {
          maker: "Schmalz",
          designation: "10.01.01.11441",
          label: "SAF 50 NBR-45 G1/4-IG",
          nominalDiameterMm: 50,
          envelopeDiameterMm: 56,
          heightMm: 33,
          massKg: 0.0308,
          theoreticalForceAt60KpaN: 100,
          vacuumThread: "G1/4-F",
          sourceUrl: "https://www.schmalz.com/en-it/products/automation-743270/vacuum-grippers-746238/vacuum-suction-cups-301609/flat-suction-cups-round-301610/flat-suction-cups-saf-303827/10.01.01.11441"
        }
      ],
      row -> ({
        source: row.sourceUrl,
        standard: null,
        standardEdition: null,
        dimensionKind: Mixed,
        conformance: NominalEnvelope,
        verifiedFields: [
          "nominalDiameterMm",
          "envelopeDiameterMm",
          "heightMm",
          "massKg",
          "theoreticalForceAt60KpaN",
          "vacuumThread"
        ]
      })));
  }

  /** The catalogue cup `designation`. */
  public static function model(designation:String):SuctionCup {
    final row = catalog().get(designation);
    return SuctionCup(row.nominalDiameterMm,
      row.heightMm,
      row.theoreticalForceAt60KpaN / 60000 * 1e6,
      null,
      Thread(row.vacuumThread),
      row);
  }

  /** The catalogue row it is, or null for a custom cup. */
  public final row:Null<SuctionCupRow>;
  /** Measured or vendor-rated sealed area in mm²; null until specified. */
  public final effectiveAreaMm2:Null<Float>;
  /** Rated overturning moment at the chosen vacuum, in N m; null if unknown. */
  public final ratedMomentNm:Null<Float>;

  public function new(public final diameter:Float,
      public final height:Float,
      ?effectiveAreaMm2:Float,
      ?ratedMomentNm:Float,
      ?vacuumInterface:PortInterface,
      ?row:SuctionCupRow) {
    if (!Math.isFinite(diameter)
      || diameter <= 0 || !Math.isFinite(height) || height <= 0) {
      throw "Suction cup needs positive dimensions";
    }
    final nominalArea = Math.PI * diameter * diameter / 4;
    if (effectiveAreaMm2 != null && (!Math.isFinite(effectiveAreaMm2) || effectiveAreaMm2 <= 0 || effectiveAreaMm2
      > nominalArea + 1e-9)) {
      throw "Suction cup effective area must fit within its nominal diameter";
    }
    if (ratedMomentNm != null && (!Math.isFinite(ratedMomentNm)
      || ratedMomentNm <= 0)) {
      throw "Suction cup moment rating must be positive and finite";
    }
    var ratingId = effectiveAreaMm2 == null ? "" : '-A${Dimension.format(effectiveAreaMm2)}';
    if (ratedMomentNm != null) ratingId += '-M${Dimension.format(ratedMomentNm)}';
    final interfaceId = switch vacuumInterface {
      case null:
        "";
      case PushIn(size):
        size == 6 ? "" : '-PI${Dimension.format(size)}';
      case Thread(name):
        '-TH$name';
      case Plug(name, pins):
        '-PL$name-$pins';
      case Coupling(key, channel):
        '-CO$key-$channel';
      case Unspecified:
        "-UNSPECIFIED";
    };
    super(row?.designation
      ?? 'SUCTION-CUP-${Dimension.format(diameter)}-${Dimension.format(height)}$ratingId$interfaceId',
      row == null ? "Generic suction cup" : '${row.maker} ${row.label} suction cup',
      "rubber",
      row == null);
    this.row = row;
    this.effectiveAreaMm2 = effectiveAreaMm2;
    this.ratedMomentNm = ratedMomentNm;
    if (isExactly(SuctionCup)) {
      addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
        .setToken("ratingsBasis", row == null ? "Assumed" : "Catalog").setToken("errorsBasis", "Assumed")
        .setToken("source", row == null ? "" : catalog().metadata(row.designation).source)));
    }
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("contact", Face, AssemblyFrames.axial(0, 0, height));
    addPort({
      name: "vacuum",
      kind: Vacuum,
      role: Consumer,
      iface: vacuumInterface ?? PushIn(6),
      required: true
    });
    addFacet(SuctionFacet(effectiveAreaMm2, ratedMomentNm, "vacuum", "contact"));
    if (row != null) {
      setMaterial("nitrile rubber NBR");
      // The published mass, its centre and inertia from a solid cylinder of the envelope.
      final radius = row.envelopeDiameterMm / 2;
      final transverse = row.massKg * (3 * radius * radius + row.heightMm * row.heightMm) / 12;
      declareMass(row.massKg,
        Vector(0, 0, row.heightMm / 2),
        InertiaTensor(transverse, 0, 0, transverse, 0, row.massKg * radius * radius / 2));
    }
  }

  /** The cup's outside diameter: a catalogue cup's lip may exceed its nominal diameter. */
  function outside():Float return row?.envelopeDiameterMm ?? diameter;

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType(
      "machinekit.pneumatic.suction-cup",
      [
        ComponentRecipeSupport.choice("model", [CUSTOM].concat(catalog().designations().copy()), CUSTOM),
        ComponentRecipeSupport.length("diameter", 40),
        ComponentRecipeSupport.length("height", 18),
        ComponentRecipeSupport.optionalScalar("effectiveAreaMm2"),
        ComponentRecipeSupport.optionalScalar("ratedMomentNm")
      ].concat(ComponentRecipeSupport.interfaceParameters("vacuumInterface")),
      // A catalogue model's row sets every other input.
      v -> v.token("model") != CUSTOM ? model(v.token("model")) : SuctionCup(v.number("diameter"),
        v.number("height"),
        v.optionalNumber("effectiveAreaMm2"),
        v.optionalNumber("ratedMomentNm"),
        ComponentRecipeSupport.interfaceFrom(v, "vacuumInterface")),
      true
    ).procured(v -> {
      final model = v.token("model");
      if (model == CUSTOM) return Buy(null, null, null);
      final row = catalog().get(model);
      return Buy(row.maker, row.designation, null);
    }).requiring(v -> {
      if (v.token("model") != CUSTOM) return [];
      final terms = [
        materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null,
          v.number("diameter")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null,
          v.number("height"))
      ];
      final area = v.optionalNumber("effectiveAreaMm2"), moment = v.optionalNumber("ratedMomentNm");
      if (area != null) {
        terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("effectiveArea", "mm2",
          area));
      }
      if (moment != null) {
        terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("ratedMoment", "N m",
          moment));
      }
      return terms.concat(materia.machine.component.Procurement.ProcurementCodec.port("vacuum",
        ComponentRecipeSupport.interfaceFrom(v, "vacuumInterface")));
    }));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(SuctionCup) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues {
    final values = materia.machine.component.ComponentValues().setNumber("diameter",
      diameter).setNumber("height", height).set("effectiveAreaMm2",
      effectiveAreaMm2
      == null ? materia.machine.component.ComponentValue.Unset
      : materia.machine.component.ComponentValue.Number(effectiveAreaMm2)).set("ratedMomentNm",
      ratedMomentNm
      == null ? materia.machine.component.ComponentValue.Unset
      : materia.machine.component.ComponentValue.Number(ratedMomentNm)).setToken("model",
      row?.designation ?? CUSTOM);
    ComponentRecipeSupport.interfaceValues(values, "vacuumInterface", port("vacuum").iface);
    return values.setToken("material", materialSpec());
  }

  override public function hasGeometry():Bool return true;

  /** Stem at the mount, flaring to the sealing lip at the contact face (`PneumaticBodies.suctionCup`). The envelope box is also the mass model. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? b.label(b.cylinderZ(outside() / 2, 0, height),
      "Envelope") : materia.machine.fluid.pneumatic.PneumaticBodies.suctionCup(b, outside(), height);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
