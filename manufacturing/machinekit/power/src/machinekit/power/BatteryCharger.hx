package machinekit.power;

import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** A floor-mounted charging station with a rated DC output and a CAD docking marker. */
class BatteryCharger extends MachineComponent {
  public static inline final DEFAULT_LENGTH:Float = 300;
  public static inline final DEFAULT_WIDTH:Float = 240;
  public static inline final DEFAULT_HEIGHT:Float = 100;
  public static inline final DEFAULT_MASS_KG:Float = 18;

  /** CAD-derived carrier base pose that clears the station footprint while docked. */
  public final dockApproach:AssemblyFrame;
  /** Maximum docking translation and heading error accepted by the charging contacts. */
  public final dockPositionToleranceMm:Float;

  public function new(public final nominalVolts:Float,
      public final outputWatts:Float,
      dockStandoff:Float,
      public final length:Float = DEFAULT_LENGTH,
      public final width:Float = DEFAULT_WIDTH,
      public final height:Float = DEFAULT_HEIGHT,
      public final massKg:Float = DEFAULT_MASS_KG,
      dockPositionToleranceMm:Float = 15,
      public final dockHeadingToleranceRad:Float = 0.02) {
    for (value in [
      nominalVolts,
      outputWatts,
      dockStandoff,
      length,
      width,
      height,
      massKg,
      dockPositionToleranceMm,
      dockHeadingToleranceRad
    ]) {
      if (!Math.isFinite(value) || value
        <= 0) {
        throw "Battery charger ratings, docking tolerances, standoff, dimensions and mass must be finite and positive";
      }
    }
    if (dockHeadingToleranceRad >= Math.PI / 2) throw "Battery charger heading tolerance must be less than 90 degrees";
    super('CHARGER-${Dimension.format(nominalVolts)}V-${Dimension.format(outputWatts)}W',
      "Floor mounted mobile battery charger",
      "painted steel",
      true);
    this.dockPositionToleranceMm = dockPositionToleranceMm;
    dockApproach = AssemblyFrame(-dockStandoff, 0, 0, 0, 0, Math.sin(Math.PI / 4), Math.cos(Math.PI / 4));
    addFacet(machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.requirement("outputVoltage", "V", null, null, nominalVolts),
      machinekit.component.Procurement.ProcurementCodec.requirement("outputPower", "W", outputWatts),
      machinekit.component.Procurement.ProcurementCodec.requirement("dockPositionTolerance", "mm", null,
        dockPositionToleranceMm),
      machinekit.component.Procurement.ProcurementCodec.requirement("dockHeadingTolerance", "rad", null,
        dockHeadingToleranceRad)
    ]));
    addFacet(machinekit.component.EngineeringMetadata(machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("dock", Mount, dockApproach);
    addPort({name: "grid", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
    addPort({name: "charge", kind: ElectricalPower, role: Supply, iface: Unspecified, required: false});
    declareMass(massKg, Vector(0, 0, height / 2));
  }

  override public function revisionFingerprint():Null<String> {
    final number = machinekit.component.ComponentNumberKey.encode;
    final inputs = [
      "BatteryCharger",
      materialSpec(),
      number(nominalVolts),
      number(outputWatts),
      number(length),
      number(width),
      number(height),
      number(massKg),
      number(dockPositionToleranceMm),
      number(dockHeadingToleranceRad)
    ];
    inputs.push(machinekit.component.FrameMath.frameKey(dockApproach));
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  /** The body as its envelope box: x along `length`, y across `width`, both centred, z up from 0 to `height`. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return b.label(b.boxBetween(-length / 2, length / 2, -width / 2, width / 2, 0, height), "Body");
  }
}
