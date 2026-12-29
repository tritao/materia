import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.project.SceneArtifact;

/** Openable Materia artifact retaining the worked axis's components and joints. */
class RbkSfuAxisPreview {
  public static function main():Void {
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) root = std.fs.Files.workingDirectory().toString();
    final directory = root + "/build/suppliers/vallder/";
    materia.machine.catalog.SupplierLibraries.setVallderDirectory(directory);
    final assembly =
      MachineAssembly.decode(std.fs.Files.readText(directory + "rbk-sfu1605-axis.assembly.json").unwrap(),
      RbkSfuAxis.registry());
    var scene = AssemblyPreview.scene(assembly, "vallder-rbk-sfu1605-axis");
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Axis preview lost its assembly definition";
    // Guide closures constrain the carriage but do not command its travel.
    // Keep the manual design coordinate independent; screwTurn follows its lead coupling.
    for (j in 0...definition.joints.length) {
      final joint = definition.joints[j];
      if (joint.id == "travel") {
        definition.joints[j] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: joint.limits,
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: true,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        };
      }
    }
    final state = materia.cad.modeling.AssemblyState(definition);
    if (state.dependentJoints().contains("travel")) throw "Travel must remain an input";
    for (position in [0.0, 100, 200]) {
      state.setJoint("travel", position);
      state.forwardKinematics();
      for (residual in state.closureResiduals()) {
        if (residual.position > 1e-6
          || residual.axis > 1e-9 || residual.rotation > 1e-9) {
          throw "Axis closure changed during travel";
        }
      }
      if (Math.abs(state.joint("screwTurn") + position * 2 * Math.PI / 5) > 1e-8) throw "Lost screw lead coupling";
    }
    // Look from the component side (+Y), rather than through the base plate.
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: materia.cad.modeling.AssemblyState(definition).record(),
      presentation: materia.project.presentation.Presentations.assembled(definition,
        Math.PI - 0.9652516631899266,
        0.5639426413606289,
        "supplier-fasteners"),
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
    final output = directory + "rbk-sfu1605-axis.mtrg";
    final bytes = SceneArtifact.encode(scene);
    final restored = SceneArtifact.decode(bytes);
    final project = restored.presentation;
    if (project == null || project.views.length == 0) throw "Axis preview lost its preferred view";
    final view = project.views[0];
    switch view.camera {
      case Frame(_, yaw, pitch, _):
        if (Math.abs(yaw - (Math.PI - 0.9652516631899266)) > 1e-10
          || Math.abs(pitch - 0.5639426413606289) > 1e-10) {
          throw "Axis preview changed its preferred view";
        }
      case _:
        throw "Axis preview lost its framing camera";
    }
    std.fs.Files.write(output, bytes).unwrap();
    println("Exported Materia assembly: " + output);
  }
}
