package materia.project.presentation;

import materia.presentation.PresentationCodec;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.presentation.AssemblyPresentation;

/** Shared producer defaults; authored and generated records use the same format. */
class Presentations {
  public static function assembled(definition:AssemblyDefinition,
      yaw:Float = -1.1,
      pitch:Float = 0.35,
      producer:String = "assembly"):AssemblyPresentation {
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    return {
      schemaVersion: PresentationCodec.VERSION,
      definition: definition.id,
      defaultView: "assembled",
      views: [materia.presentation.AssemblyPresentation.PresentationView("assembled", "Assembled",
        Frame([for (part in flat.occurrences) {
          occurrence: part.id, subtree: false
        }], yaw,
        pitch, 1.15), [], [], 0, Generated(producer))],
      explode: [],
      procedures: []
    };
  }
}
