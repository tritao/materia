package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Rotating tool nose. Its tip connector includes the fitted bit's reach. */
class ScrewdriverCarrier extends MachineComponent {

  public function new(public final bit:ScrewdriverBit, maxTorque:Float, maxSpeed:Float, strokeMm:Float,
      springRate:Float) {
    if (bit == null) throw "Screwdriver carrier needs its fitted bit";
    super("CUSTOM-SCREWDRIVER-CARRIER", "Rotating screwdriver nose", "steel", true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("maxTorque", "N m", maxTorque),
      materia.machine.component.Procurement.ProcurementCodec.requirement("maxSpeed", "rad/s", maxSpeed),
      materia.machine.component.Procurement.ProcurementCodec.requirement("stroke", "mm", null, null, strokeMm)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("bit", Mount, AssemblyFrames.axial(0, 0, 15));
    addConnector("tcp", Mount, AssemblyFrames.translation(0, 0, 15 + bit.length));
    addPort({name: "control", kind: Signal, role: Consumer, iface: ScrewdrivingInterfaces.tool(), required: true});
    addFacet(ScrewdriverFacet("tcp",
      "control",
      {maxTorque: maxTorque, maxSpeed: maxSpeed, strokeMm: strokeMm, springRate: springRate},
      bit,
      {feedJoint: "feed", spindleJoint: "spindle", strokeEncoder: "stroke"}));
  }
  override public function hasGeometry():Bool return true;
  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    "screwdriver-carrier",
    materialSpec(),
    "radius=8",
    "length=15"
  ].join("|"), 1);
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(8, 0, 15), "Nose");
}
