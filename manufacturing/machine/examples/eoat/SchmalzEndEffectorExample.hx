package eoat;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.fluid.pneumatic.PushInFitting;
import materia.machine.fluid.pneumatic.RoutedHose;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.FrameBar;
import materia.machine.robotics.RobotFlange;

/** One fixed EOAT using a catalog cup, ejector and matching threaded fitting. */
class SchmalzEndEffectorExample {
  public static function build():EndEffector {
    final result = EndEffector();
    result.group("Tool interface");
    result.addComponent("plate", EndEffectorPlate(RobotFlange(50)));
    result.group("Vacuum grip");
    result.addComponent("bar", FrameBar(30, 20, 90));
    result.addComponent("ejector", VacuumGenerator.model("10.02.01.00563"));
    result.addComponent("cup", SuctionCup.model("10.01.01.11401"));
    result.addComponent("fitting", PushInFitting("10.08.02.00203"));
    result.addComponent("hose",
      RoutedHose.stock("10.07.09.00001",
      [
        Vector(20, 0, 40),
        Vector(35, 0, 60),
        Vector(35, 0, 100),
        Vector(-30, 0, 100),
        Vector(0, 0, 90)
      ]));
    result.mount("plate", "robot");
    result.addMate("bar-mate", "fixed", "plate", "tool", "bar", "base");
    result.addMemberConnector("bar", "ejector-seat", AssemblyFrames.axial(20, 0, 20));
    result.addMate("ejector-mate", "fixed", "bar", "ejector-seat", "ejector", "mount");
    result.addMate("cup-mate", "fixed", "bar", "end", "cup", "mount");
    result.addMate("fitting-mate", "fixed", "cup", "mount", "fitting", "mount");
    result.addMate("hose-mate", "fixed", "bar", "base", "hose", "mount");
    result.connectPorts("ejector-hose", "ejector", "vacuum", "hose", "input");
    result.connectPorts("hose-fitting", "hose", "output", "fitting", "hose");
    result.connectPorts("fitting-cup", "fitting", "thread", "cup", "vacuum");
    result.exposePort("compressedAir", "ejector", "air");
    result.workingFrame("contact", "cup", "contact", true);
    return result;
  }
}
