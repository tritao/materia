package tests;

/** Focused sketch scene, panel and workflow tests (`SketchDraftCodecTests` runs in `cad/ui/tests`). */
class SketchSceneMain {
  static function main():Int {
    app.desktop.BuiltinWorkbenches.install();
    if (SketchSceneTests.main() != 0) return 1;
    if (SketchPanelTests.main() != 0) return 1;
    // The existing CAD sketch workflow (draw, apply, edit, undo) must keep working beside the tools.
    return CadPlateWorkflowTests.main();
  }
}
