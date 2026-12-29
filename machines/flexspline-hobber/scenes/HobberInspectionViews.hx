import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.presentation.AssemblyPresentation;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.presentation.Presentations;

/** Scene-authored views; the viewer has no hobber-specific presentation behavior. */
class HobberInspectionViews {
  public static function apply(scene:SceneArtifactData, machine:FlexsplineHobber,
      prefix:String = ""):SceneArtifactData {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Hobber views require an assembly definition";
    final flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    final presentation = Presentations.assembled(definition, -1.1, 0.35, "hobber");
    // Resolve the previous producer's name families once into exact occurrence selectors.
    // The stored record never uses prefix matching and will fail on renamed parts.
    final cutaway = ["enclosure/"];
    for (id in [
      "bed",
      "foot",
      "table",
      "column",
      "rail",
      "block",
      "X",
      "Z",
      "Y",
      "swivel",
      "spindle",
      "outboard",
      "drive",
      "chip",
      "coolant",
      "guard"
    ]) {
      cutaway.push(prefix + id);
    }
    function rules(families:Array<String>, mode:VisibilityMode):Array<VisibilityRule> {
      return [for (part in flat.occurrences) if (families.any(f -> part.id.startsWith(f))) {
        select: {
          occurrence: part.id,
          subtree: false
        }, mode: mode
      }];
    }
    final enclosure = rules(["enclosure/"], Hidden);
    final scale = scene.metresPerUnit;
    function view(id:String,
        label:String,
        anchor:String,
        offset:Array<Float>,
        span:Float,
        yaw:Float,
        pitch:Float,
        visibility:Array<VisibilityRule>):PresentationView return PresentationView(id,
      label,
      Anchored({occurrence: prefix + anchor, subtree: false},
      AssemblyVector(offset[0] / scale, offset[1] / scale, offset[2] / scale),
      span / scale,
      yaw,
      pitch),
      visibility,
      [],
      0,
      Generated("hobber"));
    presentation.views.push(view("cutting",
      "Tool contact (cutaway)",
      "blank",
      [0, machine.spec.tipRadius() * 0.001, (machine.spec.faceWidth - 40) * 0.0005],
      0.04,
      0.3,
      -0.4,
      rules(cutaway, Hidden)));
    presentation.views.push(view("workpiece",
      "Workpiece",
      "blank",
      [0, 0, 0],
      Math.max(0.085, machine.spec.tipRadius() * 0.003),
      -1.0,
      0.4,
      enclosure));
    presentation.views.push(view("loading", "Loading", "mandrel", [0, 0, 0.02], 0.4, -1.0, 0.5, enclosure));
    for (choice in [
      {id: "enclosure-transparent", label: "Enclosure transparent", mode: Transparent},
      {id: "enclosure-hidden", label: "Enclosure hidden", mode: Hidden}
    ]) {
      presentation.views.push(PresentationView(choice.id,
        choice.label,
        presentation.views[0].camera,
        rules(["enclosure/"], choice.mode),
        [],
        0,
        Generated("hobber")));
    }
    final external = [for (part in flat.occurrences) if (part.id.startsWith(prefix)
      && HobberEnclosureFit.external(part.id.removePrefix(prefix))) {
        select: {
          occurrence: part.id,
          subtree: false
        }, mode: Hidden
      }];
    for (entry in presentation.views) entry.visibility = entry.visibility.concat(external);
    return {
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
  }
}
