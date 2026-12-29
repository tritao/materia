package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;

/** Assumed bearing-supported output flange, carried by the driven link. Its
 * annular skirt clears the installed gearhead. The bearing running clearance is
 * represented geometrically; this component does not specify rolling elements.
 */
class CobotWristRotor extends MachineComponent {
  public function new(drawing:String, public final module:CobotJoint, public final clocking:Float = 0) {
    super('COBOT-WRIST-ROTOR-${module.size}-C${clocking}', "Rotating wrist output flange", "aluminium 6061", true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining"), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("moduleSize", "1", null, null, module.size),
      materia.machine.component.Procurement.ProcurementCodec.requirement("clocking", "rad", null, null, clocking)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("face", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null || module.bom.fingerprint == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      module.bom.fingerprint,
      materia.machine.component.ComponentNumberKey.encode(clocking)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final radius = CobotWristMount.hubRadius(module);
    final skirt = b.label(b.cutAll(b.cylinderZ(radius, -8, 0),
      [b.cylinderZ(module.pocketDiameter / 2 + 0.5, -8.1, 0.1)],
      ["Gearhead clearance"]),
      "Bearing skirt");
    final body = b.label(b.unionAll([skirt, b.label(b.cylinderZ(radius, -4, 0), "Output plate")]), "Rotor");
    final cuts = CobotWristMount.recordHousingCuts(b, module, true, clocking, -module.length);
    return b.label(b.cutAll(body, cuts.tools, cuts.labels), "Rotor interface");
  }
}
