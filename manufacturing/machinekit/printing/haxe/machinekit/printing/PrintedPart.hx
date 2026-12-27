package machinekit.printing;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/**
 * The part being printed, where the simulation lays it: a marker the size of a bead at the machine's zero, the bed's
 * front left corner at its surface, which the print replaces with the material it deposits. Origin: that corner, the
 * surface's normal along +Z. The mass is that of the marker; the deposit adds none to the simulation.
 */
class PrintedPart extends MachineComponent {
  public static inline final MARKER:Float = 1.0;

  public function new() {
    super("PRINTED-PART", "The part being printed", "plastic", true);
    addFacet(new machinekit.component.ProcurementIntent(NotSupplied));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("origin", Face, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String> {
    var number = machinekit.component.ComponentNumberKey.encode;
    return machinekit.component.BomRevision.fingerprint(["PrintedPart", materialSpec(), number(MARKER)].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.boxBetween(-MARKER / 2, MARKER / 2, -MARKER / 2, MARKER / 2, 0, MARKER * 0.2), "Marker");
}
