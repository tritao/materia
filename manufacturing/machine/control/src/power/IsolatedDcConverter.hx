package materia.machine.control.power;

import materia.cad.modeling.Vector;

/** Optional envelope dimensions, efficiency, mass and regenerative rating for an isolated DC converter. */
typedef IsolatedDcConverterOptions = {
  ?width:Float,
  ?height:Float,
  ?depth:Float,
  ?efficiency:Float,
  ?massKg:Float,
  ?regenerativePower:Float
}

/** An isolated DC supply whose input is explicitly wired to the floating pack. */
class IsolatedDcConverter extends PowerSupply {
  public final efficiency:Float;
  public final massKg:Float;

  public function new(public final inputVolts:Float,
      outputVolts:Float,
      outputAmps:Float,
      outlets:Int,
      ?options:IsolatedDcConverterOptions) {
    final width = options?.width ?? 120.0;
    final height = options?.height ?? 60.0;
    final depth = options?.depth ?? 30.0;
    final efficiency = options?.efficiency ?? 0.95;
    final massKg = options?.massKg ?? 2.0;
    final regenerativePower = options?.regenerativePower ?? 0.0;
    if (!Math.isFinite(inputVolts) || inputVolts <= 0 || !Math.isFinite(efficiency) || efficiency <= 0
      || efficiency > 1 || !Math.isFinite(massKg) || massKg <= 0) {
      throw "Invalid isolated DC converter ratings";
    }
    super(DcVoltage(outputVolts), DcCurrent(outputAmps), outlets, width, height, depth, regenerativePower);
    this.efficiency = efficiency;
    this.massKg = massKg;
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("inputVoltage", "V", null, null, inputVolts),
      materia.machine.component.Procurement.ProcurementCodec.requirement("outputVoltage", "V", null, null, outputVolts),
      materia.machine.component.Procurement.ProcurementCodec.requirement("outputCurrent", "A", outputAmps),
      materia.machine.component.Procurement.ProcurementCodec.requirement("outlets", "1", outlets),
      materia.machine.component.Procurement.ProcurementCodec.requirement("regenerativePower", "W", regenerativePower),
      materia.machine.component.Procurement.ProcurementCodec.requirement("efficiency", "1", efficiency),
      materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, width),
      materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, height),
      materia.machine.component.Procurement.ProcurementCodec.requirement("depth", "mm", null, depth)
    ]));
    addPort({name: "dc", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: true});
    for (index in 1...outlets + 1) addConversion("dc", 'power$index');
    declareMass(massKg, Vector(0, 0, depth / 2));
  }
  override function get_bom():materia.machine.component.BomItem {
    final item = super.get_bom();
    final f = materia.machine.component.Dimension.format;
    final partNumber = 'DCDC-${f(inputVolts)}-${f(voltage.volts())}V${f(current.amps())}A-${outlets}O-'
      + '${f(width)}x${f(height)}x${f(depth)}-R${f(regenerativePower)}-E${f(efficiency * 100)}';
    return {
      partNumber: partNumber,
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
  override public function revisionFingerprint():Null<String> {
    final key = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint([
      "isolated-dc-converter",
      materialSpec(),
      key(inputVolts),
      key(voltage.volts()),
      key(current.amps()),
      '$outlets',
      key(width),
      key(height),
      key(depth),
      key(regenerativePower),
      key(efficiency),
      key(massKg)
    ].join("|"), 1);
  }
  public function inputPower(watts:Float):Float {
    if (!Math.isFinite(watts)
      || watts < 0 || watts > voltage.volts() * current.amps()) {
      throw "DC converter load exceeds its output rating";
    }
    return watts / efficiency;
  }
}
