package machinekit.power;

import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.contracts.ElectricalRatings.ElectricalSource;
import machinekit.contracts.ElectricalRatings.ElectricalSupplyRating;
import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;

/** Insulated pack enclosure; electrical terminals are isolated from its mounting chassis. */
class BatteryPack extends MachineComponent implements ElectricalSource {
  public function new(public final nominalVolts:Float,
      public final capacityWh:Float,
      public final length:Float,
      public final width:Float,
      public final height:Float,
      public final massKg:Float,
      public final outlets:Int = 1) {
    for (value in [nominalVolts, capacityWh, length, width, height, massKg]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Battery needs finite positive ratings, dimensions and mass";
      }
    }
    if (outlets < 1 || outlets > 64) throw "Battery needs 1 to 64 supply ports";
    super('BATTERY-${Dimension.format(nominalVolts)}V-${Dimension.format(capacityWh)}WH-'
      + '${Dimension.format(length)}x${Dimension.format(width)}x${Dimension.format(height)}',
      "Insulated battery pack",
      "plastic",
      true);
    addFacet(machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.requirement("nominalVoltage", "V", null, null, nominalVolts),
      machinekit.component.Procurement.ProcurementCodec.requirement("capacity", "Wh", capacityWh),
      machinekit.component.Procurement.ProcurementCodec.requirement("continuousCurrent", "A",
        capacityWh / nominalVolts),
      machinekit.component.Procurement.ProcurementCodec.requirement("regenerativePower", "W", capacityWh * 0.25),
      machinekit.component.Procurement.ProcurementCodec.requirement("outlets", "1", outlets)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    for (index in 1...outlets + 1) {
      addPort({
        name: 'power$index',
        kind: ElectricalPower,
        role: Supply,
        iface: Unspecified,
        required: false
      });
    }
    addFacet(BatteryStorage(nominalVolts, capacityWh));
    declareMass(massKg, Vector(0, 0, height / 2));
  }
  override public function electricalSource():Null<ElectricalSource> return this;
  /** Assumed 1 C continuous discharge and 0.25 C regenerative charge limits of this pack. */
  public function outputRating(name:String):ElectricalSupplyRating {
    final output = port(name);
    if (output.kind != ElectricalPower || output.role != Supply) throw "Not a battery output";
    return {
      voltage: DcVoltage(nominalVolts),
      current: DcCurrent(capacityWh / nominalVolts),
      regenerativePower: capacityWh * 0.25
    };
  }
  override public function revisionFingerprint():Null<String> {
    final number = machinekit.component.ComponentNumberKey.encode;
    final inputs = [
      "BatteryPack",
      materialSpec(),
      number(nominalVolts),
      number(capacityWh),
      number(length),
      number(width),
      number(height),
      number(massKg)
    ];
    inputs.push('$outlets');
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  /** The body as its envelope box: x along `length`, y across `width`, both centred, z up from 0 to `height`. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return b.label(b.boxBetween(-length / 2, length / 2, -width / 2, width / 2, 0, height), "Body");
  }
}
