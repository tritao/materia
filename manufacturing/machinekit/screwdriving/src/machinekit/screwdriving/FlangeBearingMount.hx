package machinekit.screwdriving;

import machinekit.assembly.FlangeBearingAssembly;
import machinekit.assembly.FlangeTappedPlate;
import machinekit.standard.DeepGrooveBearing;
import materia.assembly.AssemblyFrames;

/** Existing flange bearing block seated on a tapped aluminium fixture plate. */
class FlangeBearingMount extends FastenedAssembly {
  public final flange:FlangeBearingAssembly;
  public final plate:FlangeTappedPlate;

  public function new(bearing:DeepGrooveBearing, plateEdgeMargin:Float = 10, bearingFitted:Bool = true) {
    super();
    flange = new FlangeBearingAssembly(bearing, bearingFitted);
    plate = new FlangeTappedPlate(flange.housing, flange.screw, 20, 16, 0, null, plateEdgeMargin);
    flange.addMemberConnector("housing", "mount", AssemblyFrames.axial(0, 0, 0));
    flange.exposeConnector("mount", "housing", "mount");
    addComponent("plate", plate);
    include("flange", flange);
    var mount = connector("flange/mount");
    addMate("flange-seat", "fixed", "plate", "mount", mount.instanceId, mount.connectorName);
  }
}
