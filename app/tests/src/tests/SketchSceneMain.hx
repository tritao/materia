package tests;

/** Focused sketch scene, panel, codec and workflow tests (`app/tests/haxeon.sketch.json`). */
class SketchSceneMain {
  static function main():Int {
    if (SketchDraftCodecTests.main() != 0) return 1;
    if (SketchSceneTests.main() != 0) return 1;
    if (SketchPanelTests.main() != 0) return 1;
    // The existing CAD sketch workflow (draw, apply, edit, undo) must keep working beside the tools.
    return CadPlateWorkflowTests.main();
  }
}
