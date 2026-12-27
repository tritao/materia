package app.workbench;

import app.editor.commands.CadCommands;

/** Built-in CAD workbench: parametric part modeling, sheet metal, and STEP import/export. */
class CadWorkbench {
  public static function create():Workbench {
    return new DeclaredWorkbench(new WorkbenchDescriptor("cad", "CAD", Cad,
      "Model parts from features, sheet metal and imported STEP files", true, [
        "scene.create-part",
        "scene.create-plate",
        "scene.create-bracket",
        "scene.import-step",
        "scene.export-step",
        "scene.add-face-hole",
        "scene.create-extrusion",
        "scene.create-pocket",
        "scene.create-vertical-fillet",
        "scene.create-sheet-base",
        "scene.create-sheet-flange",
        "scene.export-sheet-dxf",
        "scene.export-sheet-svg",
        "scene.roll-back-to-feature",
        "scene.roll-forward"
      ]), CadCommands.register, [
        "cad-part",
        "cad-plate",
        "cad-bracket",
        "cad-step",
        "cad-preview"
      ]);
  }
}
