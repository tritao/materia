package usability;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.tooling.ToolingBlock;
import materia.project.SceneArtifact;
import materia.toolpath.machining.MachiningArtifact;

/**
 * A three-axis mill of plain blocks with a CNC job, written as the prebuilt artifact a project's generator would leave.
 * It opens through the editor's ordinary project loader, without the compile a source project needs, which can take
 * over a minute. Lengths are millimetres; the job's own are metres.
 */
class MachineFixture {
  /** What the Mission panel and the scene card call the job. */
  public static inline final JOB = "Face test plate";
  /** The furthest each of X and Y goes, from 0. */
  public static inline final TRAVEL = 200.0;
  /** Where X and Y start. */
  public static inline final START = 50.0;
  static inline final TOOL_LENGTH = 0.03;
  static inline final PASSES = 4;

  /**
   * The job's program. The first pass, line 5, takes 12 s, so the program is still running while a journey holds it and
   * changes its speed. The later ones are quick, so a restart reaches its line soon. The cut is near the top
   * of Z because a restart first retracts there, slowly.
   */
  public static function program():String {
    final lines = ["G21 G90 G17 G54", "G0 G43 H1 Z6", "X0 Y0", "G1 Z5 F600"];
    for (pass in 0...PASSES) {
      lines.push('G1 X${pass % 2 == 0 ? 60 : 0} F${pass == 0 ? 300 : 3000}');
      lines.push('G1 Y${(pass + 1) * 4}');
    }
    lines.push("M2");
    return lines.join("\n");
  }

  public static function write(path:String):Void {
    final machine = MachineAssembly();
    function block(id:String, width:Float, depth:Float, height:Float):Void
      machine.addComponent(id, ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: width, depth: depth, height: height},
        "steel"));
    block("base", 300, 300, 20);
    block("plate", 60, 60, 15);
    block("gantry", 300, 20, 20);
    block("carriage", 40, 20, 20);
    block("spindle", 20, 20, 60);
    machine.addMemberConnector("base", "vise", AssemblyFrames.translation(50, 75, 20));
    machine.addMemberConnector("base", "rail", AssemblyFrames.translation(0, 0, 184));
    machine.addMemberConnector("gantry", "rail", AssemblyFrames.translation(0, 25, 0));
    machine.addMemberConnector("carriage", "rail", AssemblyFrames.translation(0, 25, -110));
    machine.addMate("plate-seat", "fixed", "base", "vise", "plate", "mount");
    function slide(id:String, parent:String, child:String, axis:Int, lower:Float, upper:Float, at:Float):Void {
      machine.addMateOnAxis(id, "prismatic", parent, "rail", child, "mount", {
        axis: AssemblyVector(axis == 0 ? 1 : 0, axis == 1 ? 1 : 0, axis == 2 ? 1 : 0),
        value: at,
        limits: {lower: lower, upper: upper, velocity: 100, effort: 500, acceleration: 1000}
      });
      machine.setJointJerkLimit(id, 20000, "test fixture");
    }
    slide("y", "base", "gantry", 1, 0, TRAVEL, START);
    slide("x", "gantry", "carriage", 0, 0, TRAVEL, START);
    slide("z", "carriage", "spindle", 2, -60, 0, 0);

    final scene = AssemblyPreview.scene(machine, "usability-mill");
    MachiningArtifact.attach(scene, {
      kinematicPreview: true,
      mission: {id: "face-plate", label: JOB},
      program: program(),
      axes: ["x", "y", "z"],
      spindle: "spindle",
      channelScope: "",
      workOffset: [0.05, 0.05, -0.039],
      tools: [{
        number: 1,
        length: TOOL_LENGTH,
        profile: materia.toolpath.tool.CutterProfile.flat(0.006, 0.02).encode()
      }],
      stocks: [],
      loadedTool: 1,
      loop: false
    });
    std.fs.Files.write(path, SceneArtifact.encode(scene)).unwrap();
  }
}
