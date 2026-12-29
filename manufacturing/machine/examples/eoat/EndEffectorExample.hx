package eoat;

import materia.assembly.AssemblyFrames;
import materia.machine.fluid.FluidManifold;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.EndEffectorSet;
import materia.machine.robotics.FrameBar;
import materia.machine.robotics.RobotFlange;
import materia.machine.robotics.ToolChangerMaster;
import materia.machine.robotics.ToolChangerTool;

/** Two interchangeable generic EOATs sharing one robot-side changer. */
class EndEffectorExample {
  public static function build():EndEffectorSet {
    final set = EndEffectorSet();
    set.group("Tool changer");
    set.addComponent("adapter", EndEffectorPlate(RobotFlange(50)));
    set.addComponent("master", ToolChangerMaster(1));
    set.mount("adapter", "robot");
    set.addMate("master-mate", "fixed", "adapter", "tool", "master", "robot");
    set.exposePort("robotAir", "master", "airIn1");
    set.exposePort("robotSignal", "master", "signalIn");
    set.exposePort("lock", "master", "lock");
    set.exposePort("coupledAir", "master", "airOut1");
    set.exposePort("coupledSignal", "master", "signalOut");
    set.changer("coupling",
      "master",
      "tool",
      [{robot: "coupledAir", tool: "air"}, {robot: "coupledSignal", tool: "signal"}]);
    set.addTool("short", tool(90, 25));
    set.addTool("long", tool(140, 35));
    return set;
  }

  static function tool(reach:Float, cupDiameter:Float):EndEffector {
    final result = EndEffector();
    result.group("Tool interface");
    result.addComponent("changer", ToolChangerTool(1));
    result.group("Vacuum grip");
    result.addComponent("bar", FrameBar(30, 20, reach));
    result.addComponent("manifold", FluidManifold(Pneumatic, 1));
    result.addComponent("generator", VacuumGenerator());
    result.addComponent("cup", SuctionCup(cupDiameter, 18));
    result.mount("changer", "master");
    result.addMate("bar-mate", "fixed", "changer", "payload", "bar", "base");
    result.addMemberConnector("bar", "manifold-seat", AssemblyFrames.axial(-20, 0, 25));
    result.addMemberConnector("bar", "generator-seat", AssemblyFrames.axial(20, 0, 40));
    result.addMate("manifold-mate", "fixed", "bar", "manifold-seat", "manifold", "mount");
    result.addMate("generator-mate", "fixed", "bar", "generator-seat", "generator", "mount");
    result.addMate("cup-mate", "fixed", "bar", "end", "cup", "mount");
    result.connectPorts("air-manifold", "changer", "airOut1", "manifold", "input");
    result.connectPorts("air-generator", "manifold", "out1", "generator", "air");
    result.connectPorts("vacuum-cup", "generator", "vacuum", "cup", "vacuum");
    result.exposePort("air", "changer", "airIn1");
    result.exposePort("signal", "changer", "signalIn");
    result.workingFrame("contact", "cup", "contact", true);
    return result;
  }
}
