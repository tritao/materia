package machinekit.welding;

import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Shielding gas cylinder with its regulator: a 50 litre steel bottle 1.2 m tall.
 *
 * CAD frame: standing on its base at z=0 on the origin, the regulator on top. Connector: `base`
 * (+Y along +Z). Port: the regulated `gas` outlet.
 */
class GasCylinder extends MachineComponent {
  public static inline final DIAMETER:Float = 230;
  public static inline final BOTTLE_HEIGHT:Float = 1100;
  public static inline final HEIGHT:Float = 1200;
  static inline final REGULATOR_DIAMETER:Float = 120;

  /** What the bottle holds, such as "Ar/CO2 82/18". */
  public final mixture:String;

  public function new(mixture:String = "Ar/CO2 82/18") {
    if (mixture == null || mixture == "") throw "Gas cylinder needs a gas mixture";
    super('GAS-CYLINDER-50L-${mixture.split(" ").join("-").split("/").join("-")}',
      'Shielding gas cylinder, 50 L, $mixture, with regulator',
      "painted steel",
      true);
    this.mixture = mixture;
    addFacet(machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.choice("mixture", mixture),
      machinekit.component.Procurement.ProcurementCodec.requirement("cylinderCapacity", "l", null, null, 50),
      machinekit.component.Procurement.ProcurementCodec.choice("regulator", "included")
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "gas", kind: Gas, role: Supply, iface: WeldingInterfaces.gas(), required: false});
    declareMass(75, Vector(0, 0, 0.4 * HEIGHT));
  }

  override function get_bom():machinekit.component.BomItem {
    final item = super.get_bom();
    return {
      partNumber: 'GAS-CYLINDER-50L-${mixture.toUpperCase().split(" ").join("-").split("/").join("-")}',
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: item.typeId,
      valuesKey: item.valuesKey,
      fingerprint: item.fingerprint,
      procurement: item.procurement,
      maturity: item.maturity,
      requirements: item.requirements,
      properties: item.properties,
      measure: item.measure,
      cuts: item.cuts
    };
  }

  override public function revisionFingerprint():Null<String> return machinekit.component.BomRevision.fingerprint([
    "welding-gas-cylinder",
    mixture,
    machinekit.component.ComponentNumberKey.encode(DIAMETER),
    machinekit.component.ComponentNumberKey.encode(BOTTLE_HEIGHT),
    machinekit.component.ComponentNumberKey.encode(HEIGHT),
    machinekit.component.ComponentNumberKey.encode(REGULATOR_DIAMETER)
  ].join("|"), 1);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.unionAll([
      b.label(b.cylinderZ(DIAMETER / 2, 0, BOTTLE_HEIGHT), "Bottle"),
      b.label(b.cylinderZ(REGULATOR_DIAMETER / 2, BOTTLE_HEIGHT, HEIGHT), "Regulator")
    ]), "Gas cylinder");
}
