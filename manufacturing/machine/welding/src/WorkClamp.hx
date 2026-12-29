package materia.machine.welding;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;

/** Magnetic work clamp: the return of the weld circuit. The arc closes through the workpiece
 * and back by the work lead, so a workpiece the clamp is not on cannot be welded.
 *
 * It is a magnet block that sits on a steel face of the workpiece, with the lead's lug on its
 * side: a robot cell's work lead goes to the workpiece, not to the table it lies on, because the
 * contact between a loose part and its table (scale, paint, a thin edge) is not a dependable
 * conductor, and a magnet needs no re-clamping for each part.
 *
 * CAD frame: standing on its contact face at z=0, centred over its origin in X and Y. Connector:
 * `contact` (the face, +Y along +Z: mate it to the workpiece). Port: the `lead` inlet, the end
 * of the work lead from the power source.
 */
class WorkClamp extends MachineComponent {

  public function new(public final ratedCurrentA:Float = 300, public final width:Float = 36,
      public final depth:Float = 24, public final height:Float = 20) {
    if (!(ratedCurrentA > 0)
      || !(width > 0) || !(depth > 0) || !(height > 0)) {
      throw "Work clamp needs a positive rating and dimensions";
    }
    super('WELD-WORK-CLAMP-MAGNETIC-${Dimension.format(ratedCurrentA)}A',
      'Magnetic work clamp, ${Dimension.format(ratedCurrentA)} A',
      "steel",
      true);
    addFacet(materia.machine.component.ProcurementIntent(NotSupplied, [
      materia.machine.component.Procurement.ProcurementCodec.choice("contact", "magnetic"),
      materia.machine.component.Procurement.ProcurementCodec.requirement("current", "A", ratedCurrentA)
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("contact", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "lead",
      kind: ElectricalPower, role: Consumer, iface: WeldingInterfaces.weldCable(), required: true});
    addFacet(WorkReturnFacet("lead", "contact"));
    declareMass(2.4, Vector(0, 0, 0.4 * height));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint([
      "WorkClamp",
      materialSpec(),
      number(ratedCurrentA),
      number(width),
      number(depth),
      number(height)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Magnet block");
}
