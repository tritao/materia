import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.robotics.RobotFlange;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** The tending cell's actual tool, isolated for close inspection of its services and guides. */
class TendingEndEffectorPreview {
  public static function preview():Bytes {
    final assembly = MachineAssembly();
    assembly.group("End effector");
    assembly.include("tool",
      TendingReach.tendingTool().build(RobotFlange(50)),
      AssemblyFrames.compose(AssemblyFrames.translation(0, 0, 160), AssemblyFrames.turnY(Math.PI)));
    // Compile the real pneumatic bindings with their regulated pressure. The
    // remote FRL is a service source, not part of the displayed wrist tool.
    assembly.addComponent("air", AirSupply(), AssemblyFrames.translation(0, 0, -1000));
    assembly.connectPorts("air", "air", "air", "tool", "compressedAir");
    var scene = materia.project.SceneOccurrences.remove(AssemblyPreview.scene(assembly, "tending-end-effector"),
      ["air"]);
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "End-effector preview lost its assembly";
    final presentation = materia.project.presentation.Presentations.assembled(definition, -1.1, 0.35,
      "tending-end-effector");
    presentation.views.push(materia.presentation.AssemblyPresentation.PresentationView("tool-services",
      "Tool services and guides",
      Frame([{occurrence: "tool", subtree: true}], 2.0, 0.45, 1.25),
      [],
      [],
      0,
      Generated("tending-end-effector")));
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    return SceneArtifact.encode(scene);
  }

  public static function main():Void {
    final path = std.process.Environment.arguments().length > 0
      ? std.process.Environment.arguments()[0] : "end-effector.mtrg";
    std.fs.Files.write(path, preview()).unwrap();
    println('Exported $path');
  }
}
