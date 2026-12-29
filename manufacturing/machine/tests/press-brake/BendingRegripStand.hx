import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.milling.MillPanel;

/** Narrow support rail leaves downward flanges clear; its column and floor plate carry the rail. */
class BendingRegripStand extends MachineAssembly {
  public function new() {
    super();
    group("Regrip stand");
    addComponent("foot", MillPanel(200, 200, 10));
    addComponent("column", MillPanel(40, 40, 780), AssemblyFrames.translation(0, 0, 10));
    addMemberConnector("foot", "columnSeat", AssemblyFrames.axial(0, 0, 10));
    addMate("foot-column", "fixed", "foot", "columnSeat", "column", "mount");
    addComponent("top", MillPanel(10, 200, 10), AssemblyFrames.translation(0, 0, 790));
    addMemberConnector("column", "railSeat", AssemblyFrames.axial(0, 0, 780));
    addMate("column-top", "fixed", "column", "railSeat", "top", "mount");
    addMemberConnector("top", "seat", AssemblyFrames.axial(0, 0, 10));
  }
}
