package machinekit.robotics;

import materia.assembly.AssemblyFrames;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;

/** Assumed bearing-supported output flange, carried by the driven link. Its
 * annular skirt clears the installed gearhead. The bearing running clearance is
 * represented geometrically; this component does not specify rolling elements.
 */
class CobotWristRotor extends MachineComponent {
  public final module:CobotJoint;
  public final clocking:Float;
  public function new(drawing:String, module:CobotJoint, clocking:Float = 0) {
    super('COBOT-WRIST-ROTOR-${module.size}-C${clocking}', "Rotating wrist output flange", "aluminium 6061", true);
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining"), [
      machinekit.component.Procurement.ProcurementCodec.requirement("moduleSize", "1", null, null, module.size),
      machinekit.component.Procurement.ProcurementCodec.requirement("clocking", "rad", null, null, clocking)
    ]));
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.module = module;
    this.clocking = clocking;
    addConnector("face", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null || module.bom.fingerprint == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      module.bom.fingerprint,
      machinekit.component.ComponentNumberKey.encode(clocking)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var radius = CobotWristMount.hubRadius(module);
    var skirt = b.label(b.cutAll(b.cylinderZ(radius, -8, 0), [b.cylinderZ(module.pocketDiameter / 2 + 0.5, -8.1, 0.1)],
      ["Gearhead clearance"]),
      "Bearing skirt");
    var body = b.label(b.unionAll([skirt, b.label(b.cylinderZ(radius, -4, 0), "Output plate")]), "Rotor");
    var cuts = CobotWristMount.recordHousingCuts(b, module, true, clocking, -module.length);
    return b.label(b.cutAll(body, cuts.tools, cuts.labels), "Rotor interface");
  }
}
