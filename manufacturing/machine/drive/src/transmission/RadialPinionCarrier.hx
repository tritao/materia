package materia.machine.motion.transmission;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Vector;
import materia.machine.component.BomItem;
import materia.machine.component.BomRevision;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineComponent;
import materia.machine.component.MountingHoles;
import materia.machine.component.ProcurementIntent;
import materia.machine.contracts.AxisMotor;

/** Actual motor-carrying lever. Coordinates: X along the lever, Y radial up,
 * Z along the shaft. The motor's own flange supplies every pilot/bolt cutout.
 * Spring/reducer ratings remain assumptions inherited from the design spec. */
class RadialPinionCarrier extends PreloadedPinionMount {
  public static inline final THICKNESS = 15.0;
  public function new(public final purchaseNumber:String, public final motor:MachineComponent,
      spec:PreloadedPinionMount, public final axialCentre:Float) {
    super(spec.values().setToken("layout",
      "radial-fork").setNumber("leverArm", 80).setNumber("springArm", 56).setNumber("thickness",
      THICKNESS).setNumber("pinionAxialOffset",
      axialCentre - THICKNESS));
    if (axialCentre <= THICKNESS) throw "Pinion must lie beyond the motor carrier";
    addFacet(ProcurementIntent(Buy(null, null, null), PreloadedPinionMount.recipeType().requirements(values())));
    setMaterial("steel C45");
    lockManufacturingMaterial("steel C45");
    addConnector("motor", Mount, F.translation(80, 0, 0));
    addConnector("springCup", Mount, F.translation(-56, -10, 7.5));
  }
  override public function componentType():Null<ComponentType> return null;
  override function get_bom():BomItem {
    final item = super.get_bom();
    return {
      partNumber: purchaseNumber,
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
    final motorRevision = motor.bom.fingerprint;
    if (motorRevision == null) return null;
    return BomRevision.fingerprint([
      PreloadedPinionMount.recipeType().bomKey(values()),
      motorRevision,
      ComponentNumberKey.encode(axialCentre)
    ].join("|"), 1);
  }
  /** Canonical boxes; the concentric r14 boss and r7 through bore are separate. */
  public function stockRegions():Array<Array<Float>> {
    final size = AxisMotor.of(motor).face + 12;
    return [
      [80 - size / 2, 80 + size / 2, -size / 2, size / 2, 0, 15],
      [-56.0, 80, 14, 22, 0, 15],
      [-6.0, 6, 0, 22, 0, 15],
      [-68.0, -44, -10, 22, 0, 15],
      [-66.0, -46, -10, 10, -24, 0]
    ];
  }
  /** The stock blocks and the pinion boss, with the motor's mounting holes 80 mm out and the shaft bore, as one holes step. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final parts:Array<materia.cad.parametric.Feature> = [for (r in stockRegions()) b.boxBetween(r[0], r[1], r[2], r[3],
      r[4],
      r[5])];
    parts.insert(3, b.label(b.cylinderAlong(Vector(0, 0, 0), Vector.Z(), 14, 0, 15), "Boss"));
    final stock = b.label(b.unionAll(parts), "Stock");
    final holes = MountingHoles.placed(AxisMotor.of(motor).mountingHoles(THICKNESS), F.translation(80, 0, 0));
    holes.push(MountingHoles.bore("shaft", 14, THICKNESS));
    return b.label(b.holes(stock, holes), "Motor holes and shaft bore");
  }
}
