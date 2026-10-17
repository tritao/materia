package tests;

import app.MachineKitRecipeProjectTests;

/** Default app regression entry point. */
class AppTests {
	static function main():Int {
    if (CncStartAdmissionTests.main() != 0) return 1;
		ProjectProcessTests.run();
    SceneVisibilityTests.run();
    SceneTreeSelectionTests.run();
    ViewportSelectionTests.run();
    if (StartPageTests.main() != 0) return 1;
    if (MissionJobsTests.main() != 0) return 1;
		SheetMaterialIntegrationTests.run();
		if (AppPreferencesTests.main() != 0) return 1;
		if (EditorSettingsDialogTests.main() != 0) return 1;
		if (SceneAtomicityTests.main() != 0) return 1;
		if (ProjectDocumentTests.main() != 0) return 1;
		if (EditorToolbarLayoutTests.main() != 0) return 1;
		if (EditorWorkspaceLayoutTests.main() != 0) return 1;
		if (DocumentPathTests.main() != 0) return 1;
		if (BimEditorProjectionTests.main() != 0) return 1;
		if (MachineKitRecipeProjectTests.main() != 0) return 1;
    if (WorkspaceSaveWorkerTests.main() != 0) return 1;
    if (SceneEditingTests.main() != 0) return 1;
    if (app.KinematicReplayGeometryTests.main() != 0) return 1;
    app.IdealContactAcceptanceTests.run();
    FidelityPreviewTests.run();
    if (StockSimulationTests.main() != 0) return 1;
    if (RuntimeGeometryTests.main() != 0) return 1;
    if (CosmeticThreadTests.main() != 0) return 1;
    if (MachineControlTests.main() != 0) return 1;
    if (HobbingReportTests.main() != 0) return 1;
    HobbingHandlingTests.run();
    if (WorkerObjectTests.main() != 0) return 1;
    if (SceneCollisionTests.main() != 0) return 1;
    ScriptedSetupTests.run();
    if (HumanSimulationTests.main() != 0) return 1;
    if (WorkerDemoTests.main() != 0) return 1;
    if (WorkerGalleryTests.main() != 0) return 1;
    SceneDocumentTests.run();
    return CadPlateWorkflowTests.main();
  }
}
