package materia.machine.screwdriving;

import materia.assembly.AssemblyFrames;
import materia.machine.assembly.FlangeBearingAssembly;
import materia.machine.assembly.FlangeTappedPlate;
import materia.machine.standard.DeepGrooveBearing;

/** Existing flange bearing block seated on a tapped aluminium fixture plate. */
class FlangeBearingMount extends FastenedAssembly {
  public final flange:FlangeBearingAssembly;
  public final plate:FlangeTappedPlate;

  public function new(bearing:DeepGrooveBearing, plateEdgeMargin:Float = 10, bearingFitted:Bool = true) {
    super();
    flange = FlangeBearingAssembly(bearing, bearingFitted);
    plate = FlangeTappedPlate(flange.housing, flange.screw, 20, 16, 0, null, plateEdgeMargin);
    flange.addMemberConnector("housing", "mount", AssemblyFrames.axial(0, 0, 0));
    flange.exposeConnector("mount", "housing", "mount");
    addComponent("plate", plate);
    include("flange", flange);
    final mount = connector("flange/mount");
    addMate("flange-seat", "fixed", "plate", "mount", mount.instanceId, mount.connectorName);
  }
}
