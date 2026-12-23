/** Sketch suites alone (`CADKIT_SMOKE_ENTRY=SketchFocused scripts/test-haxeon`). */
class SketchFocused {
  static function main():Int {
    SketchJacobianSmoke.run();
    ConstrainedSketchSmoke.run();
    SketchIncrementalSmoke.run();
    DiagnosisInvarianceSmoke.run();
    SketchCodecSmoke.run();
    ArcEndpointsSmoke.run();
    SketchConstraintKindsSmoke.run();
    SketchEditorSmoke.run();
    SketchContinuationSmoke.run();
    SketchToolsSmoke.run();
    SketchCommandsSmoke.run();
    SketchHudSmoke.run();
    SketchRegionsSmoke.run();
    SketchRegionSelectionSmoke.run();
    SketchCheckSmoke.run();
    SketchExternalsSmoke.run();
    SketchOperationsSmoke.run();
    SketchDiagnosisSmoke.run();
    SketchNumbersSmoke.run();
    SketchEllipseSmoke.run();
    SketchSplineSmoke.run();
    SketchConicSmoke.run();
    SketchGeometrySmoke.run();
    SketchFlipSmoke.run();
    return 0;
  }
}
