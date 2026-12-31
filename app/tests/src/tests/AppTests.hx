package tests;

import app.MachineKitRecipeProjectTests;
import std.test.Shards;

/** Sharded app regression entry point (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class AppTests {
  static function checkExit(name:String, action:() -> Int):Void {
    final code = action();
    if (code != 0) throw '$name failed with exit code $code';
  }

  static function main():Int {
    app.desktop.BuiltinWorkbenches.install();
    final everything = Shards.run([
      {name: "WorkbenchRegistryTests", run: WorkbenchRegistryTests.run},
      {name: "EditorPluginBundleTests", run: EditorPluginBundleTests.run},
      {name: "LaunchContributorTests", run: LaunchContributorTests.run},
      {name: "SceneRenderContributorTests", run: SceneRenderContributorTests.run},
      {name: "ObjectNameTests", run: ObjectNameTests.main},
      {name: "ProjectProcessTests", run: ProjectProcessTests.run},
      {name: "SceneVisibilityTests", run: SceneVisibilityTests.run},
      {name: "SceneTreeSelectionTests", run: SceneTreeSelectionTests.run},
      {name: "MoldSourceLinkTests", run: MoldSourceLinkTests.run},
      {name: "ViewportSelectionTests", run: ViewportSelectionTests.run},
      {
        name: "ViewportCoordinatesTests",
        run: () -> checkExit("ViewportCoordinatesTests", ViewportCoordinatesTests.main)
      },
      {name: "OrbitFrameTests", run: OrbitFrameTests.run},
      {name: "StartPageTests", run: () -> checkExit("StartPageTests", StartPageTests.main)},
      {name: "SimulationStopJobTests", run: SimulationStopJobTests.run},
      {name: "MissionJobsTests", run: () -> checkExit("MissionJobsTests", MissionJobsTests.main)},
      {name: "SheetMaterialIntegrationTests", run: SheetMaterialIntegrationTests.run},
      {name: "SceneControlsCardTests", run: () -> checkExit("SceneControlsCardTests", SceneControlsCardTests.main)},
      {
        name: "EditorSettingsDialogTests",
        run: () -> checkExit("EditorSettingsDialogTests", EditorSettingsDialogTests.main)
      },
      {name: "DesignHostTests", run: DesignHostTests.run},
      {name: "DesignProjectTests", run: DesignProjectTests.run},
      {name: "AssemblyContractTests", run: AssemblyContractTests.run},
      {name: "BlueprintEditorTests", run: BlueprintEditorTests.run},
      {name: "BlueprintDirectAssemblyTests", run: BlueprintDirectAssemblyTests.run},
      {name: "AssemblyWave2Tests", run: AssemblyWave2Tests.run},
      {name: "AecProductizationTests", run: AecProductizationTests.run},
      {name: "AecSourceLinkTests", run: AecSourceLinkTests.run},
      {name: "IfcSessionTests", run: IfcSessionTests.run},
      {name: "ProviderIsolationTests", run: ProviderIsolationTests.run},
      {
        name: "MatesProjectTests",
        run: () -> app.MatesProjectTests.checkMates(TestPaths.repository())
      },
      {name: "ProjectUiFrameTests", run: ProjectUiFrameTests.run},
      {name: "SceneAtomicityTests", run: () -> checkExit("SceneAtomicityTests", SceneAtomicityTests.main)},
      {name: "ProjectDocumentTests", run: () -> checkExit("ProjectDocumentTests", ProjectDocumentTests.main)},
      {name: "DocumentPathTests", run: () -> checkExit("DocumentPathTests", DocumentPathTests.main)},
      {
        name: "BimEditorProjectionTests",
        run: () -> checkExit("BimEditorProjectionTests", BimEditorProjectionTests.main)
      },
      {name: "HxonDocumentSessionTests", run: app.HxonDocumentSessionTests.run},
      {
        name: "MachineKitRecipeProjectTests",
        run: () -> checkExit("MachineKitRecipeProjectTests", MachineKitRecipeProjectTests.main)
      },
      {
        name: "WorkspaceSaveWorkerTests",
        run: () -> checkExit("WorkspaceSaveWorkerTests", WorkspaceSaveWorkerTests.main)
      },
      {name: "SceneEditingTests", run: () -> checkExit("SceneEditingTests", SceneEditingTests.main)},
      {name: "FidelityPreviewTests", run: FidelityPreviewTests.run},
      {name: "ExtrusionLibraryTests", run: () -> checkExit("ExtrusionLibraryTests", ExtrusionLibraryTests.main)},
      {name: "CameraClipRangeTests", run: () -> checkExit("CameraClipRangeTests", CameraClipRangeTests.main)},
      {name: "StockSimulationTests", run: () -> checkExit("StockSimulationTests", StockSimulationTests.main)},
      {name: "CabinetryCncAsyncTests", run: () -> checkExit("CabinetryCncAsyncTests", CabinetryCncAsyncTests.main)},
      {name: "RuntimeGeometryTests", run: () -> checkExit("RuntimeGeometryTests", RuntimeGeometryTests.main)},
      {name: "CosmeticThreadTests", run: () -> checkExit("CosmeticThreadTests", CosmeticThreadTests.main)},
      {name: "MachineControlTests", run: () -> checkExit("MachineControlTests", MachineControlTests.main)},
      {name: "WorkerObjectTests", run: () -> checkExit("WorkerObjectTests", WorkerObjectTests.main)},
      {name: "SceneCollisionTests", run: () -> checkExit("SceneCollisionTests", SceneCollisionTests.main)},
      {name: "ViewportInputHandlerTests", run: ViewportInputHandlerTests.run},
      {name: "ToolRuntimeTests", run: () -> checkExit("ToolRuntimeTests", ToolRuntimeTests.main)},
      {name: "ScriptedSetupTests", run: ScriptedSetupTests.run},
      {name: "HumanSimulationTests", run: () -> checkExit("HumanSimulationTests", HumanSimulationTests.main)},
      {name: "WorkerDemoTests", run: () -> checkExit("WorkerDemoTests", WorkerDemoTests.main)},
      {name: "WorkerGalleryTests", run: () -> checkExit("WorkerGalleryTests", WorkerGalleryTests.main)},
      {name: "SceneDocumentTests", run: SceneDocumentTests.run},
      {name: "SketchSceneTests", run: () -> checkExit("SketchSceneTests", SketchSceneTests.main)},
      {name: "SketchPanelTests", run: () -> checkExit("SketchPanelTests", SketchPanelTests.main)},
      {name: "CadPlateWorkflowTests", run: () -> checkExit("CadPlateWorkflowTests", CadPlateWorkflowTests.main)},
      {name: "CadSceneSmoke", run: () -> checkExit("CadSceneSmoke", CadSceneSmoke.main)},
      {name: "CadFeatureEdgeTests", run: CadFeatureEdgeTests.main},
      {name: "CadTimelineEditorTests", run: CadTimelineEditorTests.run},
      {name: "PendantRollbackTests", run: PendantRollbackTests.run},
      {name: "PendantStepLinkTests", run: PendantStepLinkTests.run},
      {name: "PresentationRuntimeTests", run: PresentationRuntimeTests.runSuite},
      {name: "SheetPanelsTests", run: () -> checkExit("SheetPanelsTests", SheetPanelsTests.main)},
      {name: "ProjectVariantsTests", run: () -> checkExit("ProjectVariantsTests", ProjectVariantsTests.main)},
      {
        name: "SupplierHardwareEditorTests",
        run: () -> checkExit("SupplierHardwareEditorTests", SupplierHardwareEditorTests.main)
      },
      {name: "EnclosureRuntimeTests", run: () -> checkExit("EnclosureRuntimeTests", EnclosureRuntimeTests.main)},
      {
        name: "HobberLayoutProjectTests",
        run: () -> checkExit("HobberLayoutProjectTests", HobberLayoutProjectTests.main)
      },
      {name: "MachineGroupTreeTests", run: () -> MachineGroupTreeTests.run(), weight: 2.0},
      {name: "MillMissionTests", run: () -> checkExit("MillMissionTests", MillMissionTests.main)},
      {name: "UnifiedHobberTests", run: () -> UnifiedHobberTests.run(), weight: 3.0},
      {name: "BeltDisplayTests", run: () -> checkExit("BeltDisplayTests", BeltDisplayTests.main)},
      {name: "ProjectLoadingTests", run: () -> checkExit("ProjectLoadingTests", ProjectLoadingTests.main), weight: 2.0},
      {name: "SceneAddMenuDiagnostics", run: () -> checkExit("SceneAddMenuDiagnostics", SceneAddMenuDiagnostics.main)},
      {name: "SceneTreeHoverTests", run: () -> checkExit("SceneTreeHoverTests", SceneTreeHoverTests.main)},
      {name: "SceneTreeReferenceTests", run: () -> checkExit("SceneTreeReferenceTests", SceneTreeReferenceTests.main)},
      {name: "SelectionReferenceTests", run: () -> checkExit("SelectionReferenceTests", SelectionReferenceTests.main)},
      {name: "SheetMachiningTests", run: SheetMachiningTests.main},
      {
        name: "ViewportAnnotationsTests",
        run: () -> checkExit("ViewportAnnotationsTests", ViewportAnnotationsTests.main)
      },
      {name: "AsyncExportTests", run: () -> checkExit("AsyncExportTests", AsyncExportTests.main)},
      {name: "PartCadParityTests", run: PartCadParityTests.run},
      {name: "PartDirectModelingWave2Tests", run: PartDirectModelingWave2Tests.run},
      {name: "Wave8DirectModelingUiTests", run: Wave8DirectModelingUiTests.run},
      {name: "SketcherWave2Tests", run: SketcherWave2Tests.run},
      {name: "DrawingsWave3Tests", run: DrawingsWave3Tests.run}
    ]);
    if (everything) println("App tests passed");
    return 0;
  }
}
