import machinekit.assembly.MachineAssembly;
import machinekit.milling.MillPanel;
import materia.assembly.AssemblyFrames;

/** Narrow support rail leaves downward flanges clear; its column and floor plate carry the rail. */
class BendingRegripStand extends MachineAssembly {
  public function new() {
    super();
    group("Regrip stand");
    addComponent("foot", new MillPanel(200, 200, 10));
    addComponent("column", new MillPanel(40, 40, 780), AssemblyFrames.translation(0, 0, 10));
    addMemberConnector("foot", "columnSeat", AssemblyFrames.axial(0, 0, 10));
    addMate("foot-column", "fixed", "foot", "columnSeat", "column", "mount");
    addComponent("top", new MillPanel(10, 200, 10), AssemblyFrames.translation(0, 0, 790));
    addMemberConnector("column", "railSeat", AssemblyFrames.axial(0, 0, 780));
    addMate("column-top", "fixed", "column", "railSeat", "top", "mount");
    addMemberConnector("top", "seat", AssemblyFrames.axial(0, 0, 10));
  }
}
