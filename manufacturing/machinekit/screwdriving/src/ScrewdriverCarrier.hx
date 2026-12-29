package machinekit.screwdriving;

import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Rotating tool nose. Its tip connector includes the fitted bit's reach. */
class ScrewdriverCarrier extends MachineComponent {

  public function new(public final bit:ScrewdriverBit, maxTorque:Float, maxSpeed:Float, strokeMm:Float,
      springRate:Float) {
    if (bit == null) throw "Screwdriver carrier needs its fitted bit";
    super("CUSTOM-SCREWDRIVER-CARRIER", "Rotating screwdriver nose", "steel", true);
    addFacet(machinekit.component.ProcurementIntent(Buy(null, null, null), [
      machinekit.component.Procurement.ProcurementCodec.requirement("maxTorque", "N m", maxTorque),
      machinekit.component.Procurement.ProcurementCodec.requirement("maxSpeed", "rad/s", maxSpeed),
      machinekit.component.Procurement.ProcurementCodec.requirement("stroke", "mm", null, null, strokeMm)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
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
  override public function revisionFingerprint():Null<String> return machinekit.component.BomRevision.fingerprint([
    "screwdriver-carrier",
    materialSpec(),
    "radius=8",
    "length=15"
  ].join("|"), 1);
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(8, 0, 15), "Nose");
}
