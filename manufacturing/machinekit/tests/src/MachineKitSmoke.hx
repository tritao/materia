import CadKit;
import CncRouterPreview.CncRouterChecks;
import CoreXyPlotterPreview.CoreXyPlotterChecks;
import CoreXyPrinterPreview.CoreXyPrinterChecks;
import FoamCutterPreview.FoamCutterChecks;
import GantryPickerPreview.GantryPickerChecks;
import MobileBasePreview.MobileBaseChecks;
import OverheadArmPreview.OverheadArmChecks;
import RobotArmPreview.RobotArmChecks;
import RobotWelderPreview.RobotWelderChecks;
import TrackArmPreview.TrackArmChecks;
import eoat.EndEffectorExampleChecks;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.InstancePath;
import machinekit.document.MachineKitRecipes;
import machinekit.testing.AxisBuilderChecks;
import materia.project.SceneArtifact;
import std.test.Shards;

/** The MachineKit suite: every group, in order, as independent shards. */
class MachineKitSmoke {
  /**
   * The groups of this suite, each independent of the others, so that the workspace can run them as parallel shards and one
   * run can pick a few: `-- --only BomExampleTests,Pendant*`, `-- --list`, `-- --keep-going` (see `std.test.Shards`).
   */
  static function main():Void {
    // These groups inspect model/CAD/planner data; none claims a dynamics
    // result. An accidental simulation construction fails this declaration.
    nativekit.sim.SimulationAcceptance.run("MachineKit model checks",
      nativekit.sim.SimulationRequirement.Model,
      runModelChecks);
  }

  static function runModelChecks():Void {
    var groups:Array<std.test.Shards.TestGroup> = [{
      name: "PartRecordingTests",
      run: PartRecordingTests.run,
      weight: 0.01
    }, {
      name: "BomDocumentTests",
      run: BomDocumentTests.run,
      weight: 0.01
    }, {
      name: "BomExampleTests",
      run: BomExampleTests.run,
      weight: 0.01
    }, {
      name: "PartNumberKeyTests",
      run: PartNumberKeyTests.run,
      weight: 0.01
    }, {
      name: "ProcurementTests",
      run: ProcurementTests.run,
      weight: 0.01
    }, {
      name: "ControllerWiringTests",
      run: ControllerWiringTests.run,
      weight: 0.01
    }, {
      name: "OperatorProfileTests",
      run: OperatorProfileTests.run,
      weight: 0.05
    }, {
      name: "PendantCompilerTests",
      run: PendantCompilerTests.run,
      weight: 0.05
    }, {
      name: "PendantJogDriverTests",
      run: PendantJogDriverTests.run,
      weight: 0.05
    }, {
      name: "PanelLayoutTests",
      run: PanelLayoutTests.run,
      weight: 0.3
    }, {
      name: "PendantTests",
      run: PendantTests.run,
      weight: 0.5
    }, {
      name: "HmiPartsTests",
      run: HmiPartsTests.run,
      weight: 0.5
    }, {
      name: "TendingCell.TendingMissionChecks",
      run: () -> TendingCell.TendingMissionChecks.run(),
      weight: 1.0
    }, {
      name: "FastenerThreadTests",
      run: FastenerThreadTests.run,
      weight: 0.05
    }, {
      name: "FastenerDataTests",
      run: FastenerDataTests.run,
      weight: 0.05
    }, {
      name: "FasteningTests",
      run: FasteningTests.run,
      weight: 0.05
    }, {
      name: "ScrewdriverProcessTests",
      run: ScrewdriverProcessTests.run,
      weight: 0.05
    }, {
      name: "ScrewdrivingMissionTests",
      run: ScrewdrivingMissionTests.run,
      weight: 0.05
    }, {
      name: "ScrewRecoveryTests",
      run: ScrewRecoveryTests.run,
      weight: 0.05
    }, {
      name: "ScrewdrivingEquipmentTests",
      run: ScrewdrivingEquipmentTests.run,
      weight: 1.5
    }, {
      name: "AssemblyStagingTests",
      run: AssemblyStagingTests.run,
      weight: 0.1
    }, {
      name: "DrilledCollisionTests",
      run: DrilledCollisionTests.run,
      weight: 0.2
    }, {
      name: "AssemblyPoseTests",
      run: AssemblyPoseTests.run,
      weight: 0.05
    }, {
      name: "AssemblyRecipeTests",
      run: AssemblyRecipeTests.run,
      weight: 0.1
    }, {
      name: "AxisBuilderChecks",
      run: () -> AxisBuilderChecks.run(),
      weight: 1.0
    }, {
      name: "AssemblyIntegrityTests",
      run: () -> AssemblyIntegrityTests.run(),
      weight: 1.0
    }, {
      name: "FrameAnalysisTests",
      run: () -> FrameAnalysisTests.run(),
      weight: 1.0
    }, {
      name: "FoamComponentsTests",
      run: () -> FoamComponentsTests.run(),
      weight: 0.5
    }, {
      name: "ManufacturingRouteTests",
      run: () -> ManufacturingRouteTests.run(),
      weight: 1.0
    }, {
      name: "NutBlockTests",
      run: () -> NutBlockTests.run(),
      weight: 1.0
    }, {
      name: "SheetRouterChecks",
      run: () -> SheetRouterChecks.run(),
      weight: 4.0
    }, {
      name: "SheetRouterSizingChecks",
      run: () -> SheetRouterSizingChecks.run(),
      weight: 1.0
    }, {
      name: "GantryChecks",
      run: () -> GantryChecks.run(),
      weight: 1.0
    }, {
      name: "RotaryHeadCheck",
      run: () -> RotaryHeadCheck.run(),
      weight: 1.0
    }, {
      name: "LinearTrackCheck",
      run: () -> LinearTrackCheck.run(),
      weight: 1.0
    }, {
      name: "TrackArmChecks",
      run: () -> TrackArmChecks.run(),
      weight: 1.0
    }, {
      name: "OverheadArmChecks",
      run: () -> OverheadArmChecks.run(),
      weight: 1.0
    }, {
      name: "GantryPickerChecks",
      run: () -> GantryPickerChecks.run(),
      weight: 1.0
    }, {
      name: "BenchMillPreview.BenchMillChecks",
      run: () -> BenchMillPreview.BenchMillChecks.run(),
      weight: 1.0
    }, {
      name: "BenchMillGuideLoads.bare",
      run: () -> BenchMillGuideLoads.run(new BenchMill(), SceneArtifact.decode(BenchMillPreview.mill()), ""),
      weight: 1.0
    }, {
      name: "BenchMillPreview.EnclosedMillChecks",
      run: () -> BenchMillPreview.EnclosedMillChecks.run(),
      weight: 1.0
    }, {name: "BenchMillGuideLoads.enclosed", run: () -> {
      var cell = new EnclosedBenchMill();
      BenchMillGuideLoads.run(cell.mill, SceneArtifact.decode(BenchMillPreview.enclosure()), "mill/");
    }, weight: 1.0}, {name: "GuideSupportTests", run: () -> GuideSupportTests.run(), weight: 1.0}, {
      name: "TendingReach",
      run: () -> TendingReach.run(),
      weight: 1.0
    }, {
      name: "TendingControllers.TendingControllerChecks",
      run: () -> TendingControllers.TendingControllerChecks.run(),
      weight: 1.0
    }, {
      name: "MotorBrakeTests",
      run: () -> MotorBrakeTests.run(),
      weight: 0.5
    }, {
      name: "CobotArmPreview.CobotArmChecks",
      run: () -> CobotArmPreview.CobotArmChecks.run(),
      weight: 1.0
    }, {
      name: "MobileWelderChecks",
      run: () -> MobileWelderChecks.run(false),
      weight: 1.0
    }, {
      name: "FlexsplineHobberChecks",
      run: () -> FlexsplineHobberChecks.run(),
      weight: 0.1
    }, {
      name: "HobberPartTests",
      run: () -> HobberPartTests.run(),
      weight: 0.1
    }, {
      name: "MillPartTests",
      run: () -> MillPartTests.run(),
      weight: 1.0
    }, {
      name: "PneumaticPartTests",
      run: () -> PneumaticPartTests.run(),
      weight: 1.0
    }, {
      name: "HydraulicPartTests",
      run: () -> HydraulicPartTests.run(),
      weight: 0.5
    }, {
      name: "ToolProfileTests",
      run: () -> ToolProfileTests.run(),
      weight: 0.1
    }, {
      name: "ToolLayoutTests",
      run: () -> ToolLayoutTests.run(),
      weight: 0.1
    }, {
      name: "PressBrakeInterfaceTests",
      run: () -> PressBrakeInterfaceTests.run(),
      weight: 0.1
    }, {
      name: "PressBrakePartTests",
      run: () -> PressBrakePartTests.run(),
      weight: 0.1
    }, {
      name: "PressRamBrakingTests",
      run: () -> PressRamBrakingTests.run(),
      weight: 0.1
    }, {
      name: "PressRamStandstillTests",
      run: () -> PressRamStandstillTests.run(),
      weight: 0.1
    }, {
      name: "SwitchSourceChecks",
      run: () -> SwitchSourceChecks.run(),
      weight: 0.5
    }, {
      name: "BendFollowChecks",
      run: () -> BendFollowChecks.run(),
      weight: 0.5
    }, {
      name: "BendingVacuumToolChecks",
      run: () -> BendingVacuumToolChecks.run(),
      weight: 0.5
    }, {
      name: "PressBrakeDeviceChecks",
      run: () -> PressBrakeDeviceChecks.run(),
      weight: 0.1
    }, {
      name: "BendingControllersChecks",
      run: () -> BendingControllersChecks.run(),
      weight: 0.5
    }, {
      name: "BendingStockClearanceChecks",
      run: () -> BendingStockClearanceChecks.run(),
      weight: 0.3
    }, {
      name: "BendingSupportClearanceChecks",
      run: () -> BendingSupportClearanceChecks.run(),
      weight: 0.3
    }, {
      name: "BendingStrokeWindingChecks",
      run: () -> BendingStrokeWindingChecks.run(),
      weight: 0.5
    }, {
      name: "BendingCarriedClearanceChecks",
      run: () -> BendingCarriedClearanceChecks.run(),
      weight: 0.5
    }, {
      name: "BendingSupportChecks",
      run: () -> BendingSupportChecks.run(),
      weight: 1.0
    }, {
      name: "BendingOpeningChecks",
      run: () -> BendingOpeningChecks.run(),
      weight: 1.0
    }, {
      name: "PressAssemblyIntegrityChecks",
      run: () -> PressAssemblyIntegrityChecks.run(),
      weight: 2.0
    }, {
      name: "PressBrakeChecks",
      run: () -> PressBrakeChecks.run(),
      weight: 1.0
    }, {
      name: "namedStepperFaces",
      run: ComponentCatalogTests.namedStepperFaces,
      weight: 0.1
    }, {
      name: "MachineKitNamingAudit",
      run: MachineKitNamingAudit.run,
      weight: 0.4
    }, {
      name: "MachineAssemblyDescriptionTests",
      run: MachineAssemblyDescriptionTests.run,
      weight: 10.5
    }, {
      name: "EndEffectorTests",
      run: EndEffectorTests.run,
      weight: 0.05
    }, {
      name: "EndEffectorSetTests",
      run: EndEffectorSetTests.run,
      weight: 0.05
    }, {
      name: "GripperIntegrityTests",
      run: GripperIntegrityTests.run,
      weight: 1.0
    }, {
      name: "EndEffectorComponentTests",
      run: EndEffectorComponentTests.run,
      weight: 0.05
    }, {
      name: "EndEffectorExampleChecks",
      run: EndEffectorExampleChecks.run,
      weight: 0.1
    }, {
      name: "RobotArmChecks",
      run: RobotArmChecks.run,
      weight: 0.6
    }, {
      name: "RobotArmAnalyticTests.main",
      run: RobotArmAnalyticTests.main,
      weight: 3.0
    }, {
      name: "RobotArmPhysicalTests.main",
      run: RobotArmPhysicalTests.main,
      weight: 3.0
    }, {
      name: "CncRouterChecks",
      run: CncRouterChecks.run,
      weight: 4
    }, {
      name: "FoldedZRouterCheck.main",
      run: FoldedZRouterCheck.main,
      weight: 5.1
    }, {
      name: "MobileBaseChecks",
      run: MobileBaseChecks.run,
      weight: 2
    }, {
      name: "RobotWelderChecks",
      run: RobotWelderChecks.run,
      weight: 11.3
    }, {
      name: "CoreXyPlotterChecks",
      run: CoreXyPlotterChecks.run,
      weight: 2.7
    }, {
      name: "FoamCutterChecks",
      run: FoamCutterChecks.run,
      weight: 3.0
    }, {
      name: "CoreXyDriveTests",
      run: CoreXyDriveTests.run,
      weight: 0.5
    }, {
      name: "PrintingPartTests",
      run: PrintingPartTests.run,
      weight: 0.3
    }, {
      name: "PrintingJobBindingTests",
      run: PrintingJobBindingTests.run,
      weight: 0.5
    }, {
      name: "CoreXyPrinterChecks",
      run: CoreXyPrinterChecks.run,
      weight: 4
    }, {
      name: "PrinterKlipperTests",
      run: PrinterKlipperTests.run,
      weight: 3
    }, {
      name: "assemblyPreviewSharing",
      run: ComponentContractTests.assemblyPreviewSharing,
      weight: 0.05
    }, {
      name: "RecipeContractTests",
      run: RecipeContractTests.run,
      weight: 7.1
    }, {
      name: "SupplierEnvelopeTests",
      run: SupplierEnvelopeTests.run,
      weight: 0.1
    }, {
      name: "MotorDriverTests",
      run: MotorDriverTests.run,
      weight: 0.05
    }, {
      name: "PowerSupplyTests",
      run: PowerSupplyTests.run,
      weight: 0.05
    }, {
      name: "GearboxTests",
      run: GearboxTests.run,
      weight: 0.05
    }, {
      name: "componentRecipes",
      run: ComponentCatalogTests.componentRecipes,
      weight: 5.5
    }, {
      name: "documentRecipes",
      run: ComponentCatalogTests.documentRecipes,
      weight: 0.2
    }, {
      name: "documentPreview",
      run: ComponentCatalogTests.documentPreview,
      weight: 0.4
    }, {
      name: "MachineKitReferenceTests",
      run: MachineKitReferenceTests.run,
      weight: 0.05
    }, {
      name: "massProperties",
      run: ComponentContractTests.massProperties,
      weight: 0.05
    }, {
      name: "dimensions",
      run: ComponentCatalogTests.dimensions,
      weight: 0.05
    }, {
      name: "catalogMetadata",
      run: ComponentCatalogTests.catalogMetadata,
      weight: 0.05
    }, {
      name: "bearings",
      run: StandardPartTests.bearings,
      weight: 0.05
    }, {
      name: "screws",
      run: StandardPartTests.screws,
      weight: 0.05
    }, {
      name: "motors",
      run: StandardPartTests.motors,
      weight: 0.1
    }, {
      name: "fasteners",
      run: StandardPartTests.fasteners,
      weight: 0.05
    }, {
      name: "shafts",
      run: StandardPartTests.shafts,
      weight: 0.05
    }, {
      name: "shaftHardware",
      run: StandardPartTests.shaftHardware,
      weight: 0.05
    }, {
      name: "structural",
      run: StructuralPartTests.structural,
      weight: 0.3
    }, {
      name: "gears",
      run: TransmissionPartTests.gears,
      weight: 3.7
    }, {
      name: "flangeBearingAssembly",
      run: TransmissionPartTests.flangeBearingAssembly,
      weight: 0.1
    }, {
      name: "pillowBlock",
      run: TransmissionPartTests.pillowBlock,
      weight: 0.1
    }, {
      name: "wheels",
      run: TransmissionPartTests.wheels,
      weight: 0.05
    }, {
      name: "linearAxis",
      run: StructuralPartTests.linearAxis,
      weight: 0.2
    }, {
      name: "linearRailGuide",
      run: StructuralPartTests.linearRailGuide,
      weight: 0.05
    }, {
      name: "pickingFrames",
      run: StructuralPartTests.pickingFrames,
      weight: 0.5
    }, {
      name: "catalogExtras",
      run: StandardPartTests.catalogExtras,
      weight: 0.2
    }, {
      name: "robotics",
      run: RobotPartTests.robotics,
      weight: 0.3
    }, {
      name: "armParts",
      run: RobotPartTests.armParts,
      weight: 0.05
    }, {
      name: "assembly",
      run: ComponentContractTests.assembly,
      weight: 0.05
    }, {
      name: "ports",
      run: ComponentContractTests.ports,
      weight: 0.05
    }, {
      name: "RouterRebuildBench",
      run: RouterRebuildBench.main,
      weight: 0.5
    }, {
      name: "EaikModelExport",
      run: EaikModelExport.main,
      weight: 0.5
    }, {
      name: "SheetRouterAxesTests",
      run: SheetRouterAxesTests.main,
      weight: 1.0
    }, {
      name: "SheetRouterFemChecks",
      run: SheetRouterFemChecks.main,
      weight: 1.0
    }, {
      name: "MobileWelderStationTests",
      run: MobileWelderStationTests.main,
      weight: 0.5
    }, {
      name: "RackCallerChecks",
      run: () -> RackCallerChecks.run(),
      weight: 1.0
    }, {
      name: "RouterRackMountChecks",
      run: () -> RouterRackMountChecks.run(),
      weight: 1.0
    }, {
      name: "CableChainBindingTests",
      run: CableChainBindingTests.main,
      weight: 0.5
    }, {
      name: "RouterMountClearanceTests",
      run: RouterMountClearanceTests.main,
      weight: 0.5
    }, {
      name: "ScrewControllerTests",
      run: ScrewControllerTests.run,
      weight: 0.2
    }, {
      name: "FormerManufacturingTests",
      run: FormerManufacturingTests.main,
      weight: 1.0
    }, {
      name: "WeldProbeTests",
      run: WeldProbeTests.main,
      weight: 0.5
    }, {
      name: "MobileWeldStationChecks",
      run: MobileWeldStationChecks.main,
      weight: 0.5
    }, {
      name: "LaserCadTests",
      run: LaserCadTests.main,
      weight: 0.3
    }, {
      name: "StationViewTests",
      run: () -> StationViewTests.run([]),
      weight: 1.0
    }];
    var everything = Shards.run([for (entry in groups) {
      name: entry.name,
      weight: entry.weight,
      run: () -> nativekit.sim.SimulationAcceptance.run(entry.name,
        nativekit.sim.SimulationRequirement.Model,
        entry.run)
    }]);
    if (everything) trace("MachineKit smoke passed");
  }
}
