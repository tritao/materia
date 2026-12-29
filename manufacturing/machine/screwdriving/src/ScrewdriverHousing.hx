package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Optional drive ratings and purchase designation for `ScrewdriverHousing`. */
typedef ScrewdriverHousingOptions = {
  ?powered:Bool,
  ?maxTorque:Float,
  ?maxSpeed:Float,
  ?strokeMm:Float,
  ?springRate:Float,
  ?purchaseNumber:String
}

/** Assumed motor/gearbox or slide collar, kept as separate bodies for the real tool joints. */
class ScrewdriverHousing extends MachineComponent {
  final powered:Bool;

  public function new(name:String, public final length:Float, public final radius:Float,
      ?options:ScrewdriverHousingOptions) {
    if (!Math.isFinite(length) || length <= 0
      || !Math.isFinite(radius) || radius <= 0) {
      throw "Screwdriver body needs finite positive dimensions";
    }
    final powered = options?.powered ?? false;
    final maxTorque = options?.maxTorque;
    final maxSpeed = options?.maxSpeed;
    final strokeMm = options?.strokeMm;
    final springRate = options?.springRate;
    final purchaseNumber = options?.purchaseNumber;
    this.powered = powered;
    final number = purchaseNumber
      ?? MachineComponent.customDesignation(powered ? "SCREWDRIVER-DRIVE" : "SCREWDRIVER-SLIDE",
      {
        length: length,
        radius: radius,
        maxTorque: maxTorque,
        maxSpeed: maxSpeed,
        stroke: strokeMm,
        springRate: springRate
      });
    super(number, name, "aluminium 6061", true);
    final terms = [
      materia.machine.component.Procurement.ProcurementCodec.choice("kind",
        powered ? "powered screwdriver" : "feed slide"),
      materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length),
      materia.machine.component.Procurement.ProcurementCodec.requirement("radius", "mm", null, null, radius)
    ];
    if (maxTorque != null) {
      terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("maxTorque", "N m",
        maxTorque));
    }
    if (maxSpeed != null) {
      terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("maxSpeed", "rad/s",
        maxSpeed));
    }
    if (strokeMm != null) {
      terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("stroke", "mm", null,
        null, strokeMm));
    }
    if (springRate != null) {
      terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("springRate",
        "N/mm", springRate));
    }
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), terms));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("end", Mount, AssemblyFrames.axial(0, 0, length));
    if (powered) {
      addPort({
        name: "power",
        kind: ElectricalPower,
        role: Consumer,
        iface: ScrewdrivingInterfaces.tool(),
        required: true
      });
    }
    addPort({name: "control", kind: Signal, role: Consumer, iface: ScrewdrivingInterfaces.tool(), required: true});
    addPort({name: "bitControl", kind: Signal, role: Supply, iface: ScrewdrivingInterfaces.tool(), required: false});
    addPort({name: "vacuum", kind: Vacuum, role: Consumer, iface: ScrewdrivingInterfaces.vacuum(), required: true});
    addPort({name: "bitVacuum", kind: Vacuum, role: Supply, iface: ScrewdrivingInterfaces.vacuum(), required: false});
    addBridge("control", "bitControl");
    addBridge("vacuum", "bitVacuum");
  }
  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    "screwdriver-housing",
    materialSpec(),
    materia.machine.component.ComponentNumberKey.encode(length),
    materia.machine.component.ComponentNumberKey.encode(radius),
    powered ? "powered" : "slide"
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(radius, 0, length), "Body");
}
