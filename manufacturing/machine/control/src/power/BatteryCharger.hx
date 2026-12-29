package materia.machine.control.power;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/** Optional envelope dimensions, mass and docking tolerances for a battery charger. */
typedef BatteryChargerOptions = {
  ?length:Float,
  ?width:Float,
  ?height:Float,
  ?massKg:Float,
  ?dockPositionToleranceMm:Float,
  ?dockHeadingToleranceRad:Float
}

/** A floor-mounted charging station with a rated DC output and a CAD docking marker. */
class BatteryCharger extends MachineComponent {
  public static inline final DEFAULT_LENGTH:Float = 300;
  public static inline final DEFAULT_WIDTH:Float = 240;
  public static inline final DEFAULT_HEIGHT:Float = 100;
  public static inline final DEFAULT_MASS_KG:Float = 18;

  public final length:Float;
  public final width:Float;
  public final height:Float;
  public final massKg:Float;
  /** CAD-derived carrier base pose that clears the station footprint while docked. */
  public final dockApproach:AssemblyFrame;
  /** Maximum docking translation and heading error accepted by the charging contacts. */
  public final dockPositionToleranceMm:Float;
  public final dockHeadingToleranceRad:Float;

  public function new(public final nominalVolts:Float,
      public final outputWatts:Float,
      dockStandoff:Float,
      ?options:BatteryChargerOptions) {
    final length = options?.length ?? DEFAULT_LENGTH;
    final width = options?.width ?? DEFAULT_WIDTH;
    final height = options?.height ?? DEFAULT_HEIGHT;
    final massKg = options?.massKg ?? DEFAULT_MASS_KG;
    final dockPositionToleranceMm = options?.dockPositionToleranceMm ?? 15.0;
    final dockHeadingToleranceRad = options?.dockHeadingToleranceRad ?? 0.02;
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
    this.length = length;
    this.width = width;
    this.height = height;
    this.massKg = massKg;
    this.dockPositionToleranceMm = dockPositionToleranceMm;
    this.dockHeadingToleranceRad = dockHeadingToleranceRad;
    dockApproach = AssemblyFrame(-dockStandoff, 0, 0, 0, 0, Math.sin(Math.PI / 4), Math.cos(Math.PI / 4));
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("outputVoltage", "V", null, null,
        nominalVolts),
      materia.machine.component.Procurement.ProcurementCodec.requirement("outputPower", "W", outputWatts),
      materia.machine.component.Procurement.ProcurementCodec.requirement("dockPositionTolerance", "mm", null,
        dockPositionToleranceMm),
      materia.machine.component.Procurement.ProcurementCodec.requirement("dockHeadingTolerance", "rad", null,
        dockHeadingToleranceRad)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("base", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("dock", Mount, dockApproach);
    addPort({name: "grid", kind: ElectricalPower, role: Consumer, iface: Unspecified, required: false});
    addPort({name: "charge", kind: ElectricalPower, role: Supply, iface: Unspecified, required: false});
    declareMass(massKg, Vector(0, 0, height / 2));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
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
    inputs.push(materia.machine.component.FrameMath.frameKey(dockApproach));
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  /** The body as its envelope box: x along `length`, y across `width`, both centred, z up from 0 to `height`. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return b.label(b.boxBetween(-length / 2, length / 2, -width / 2, width / 2, 0, height), "Body");
  }
}
