/** The ProjectKit suite: runs every group in order. */
class ProjectKitTests {
  static function main():Void {
    PresentationTests.run();
    ProjectKitTestSupport.assertions += LaunchPathsTests.run();
    ProjectKitTestSupport.assertions += CheckedOperationTests.run();
    ProjectKitTestSupport.assertions += DrawingProjectionTests.run();
    ProjectKitTestSupport.assertions += DrawingExplodeTests.run();
    ProjectKitTestSupport.assertions += ShadedMeshRendererTests.run();
    ProjectKitTestSupport.assertions += CanonicalJsonTests.run(ProjectKitTestSupport.sceneData());
    ProjectKitTestSupport.assertions += CommandTests.run(ProjectKitTestSupport.sceneData());
    SceneScrewTests.run();
    SceneScrewFeederTests.run();
    SceneBlowFeedTests.run();
    MaterialLibraryTests.lengthUnits();
    AssemblyDefinitionTests.assembly();
    AssemblyDefinitionTests.hydraulic();
    AssemblyDefinitionTests.homingDependencies();
    AssemblyDefinitionTests.frames();
    SceneArtifactTests.sourceLinks();
    SceneArtifactTests.scene();
    SceneProcessToolTests.screwEntrySearchProfile();
    SceneMachineTests.machineMetadata();
    SceneMachineTests.machining();
    SceneMachineTests.printing();
    ProjectKitTestSupport.assertions += SceneWireCuttingTests.run();
    SceneMissionTests.mobileBase();
    SceneMissionTests.toolChangerMission();
    SceneMissionTests.perControllerPrograms();
    SceneProcessToolTests.torchTool();
    AssemblyDefinitionTests.bodies();
    AssemblyOccurrenceSourceTests.run();
    AssemblyLargePartsTests.main();
    MaterialLibraryTests.library();
    SceneArtifactTests.typedDecode();
    AssemblyDefinitionTests.homeSwitchLimit();
    MaterialLibraryTests.customMaterials();
    HardwareWireTests.run();
    AssemblyDefinitionCodecResultTests.run();
    ProgramErrorMessageTests.main();
    println('ProjectKit tests passed (${ProjectKitTestSupport.assertions} assertions)');
  }
}
