import materia.machine.testing.SupplierCadAvailability;
import std.test.Shards;

/** Sharded MachineKit core, catalog, mounting, casting, and tooling tests (`--shard I/N`, `--only A,B*`, `--list`). */
class MachineKitCoreTests {
  static function checkExit(name:String, action:() -> Int):Void {
    final code = action();
    if (code != 0) throw '$name failed with exit code $code';
  }

  /** Every casting's aggregate review; the hobber's castings only where their supplier CAD is installed. */
  static function aggregateReview():Void {
    final hobber = SupplierCadAvailability.hasHzMotion(["M60D-BK12-C", "BF12"],
      "CastingAggregateReview (hobber castings)");
    CastingAggregateReview.run(null, hobber ? null : CastingAggregateReview.MILL);
  }

  /** A group that inspects model, CAD or planner data only: constructing a simulation in it fails. */
  static function modelCheck(name:String, action:() -> Void):std.test.Shards.TestGroup return {
    name: name,
    run: () -> nativekit.sim.SimulationAcceptance.run(name,
      nativekit.sim.SimulationRequirement.Model,
      action)
  };

  public static function main():Void {
    final everything = Shards.run([
      {
        name: "TimingBeltPartsTests",
        run: () -> checkExit("TimingBeltPartsTests", TimingBeltPartsTests.main)
      },
      {name: "CastingTests", run: CastingTests.run},
      {name: "EnclosureGeometryChecks", run: EnclosureGeometryChecks.main},
      {name: "ExtrusionTests", run: ExtrusionTests.main},
      {name: "LevelingFootTests", run: LevelingFootTests.main},
      modelCheck("AssemblyIntegrityTests", AssemblyIntegrityTests.run),
      {name: "BeltPoseTests", run: BeltPoseTests.main},
      {name: "BoardEnvelopeTests", run: BoardEnvelopeTests.run},
      modelCheck("BomDocumentTests", BomDocumentTests.run),
      {name: "ComponentRegistryTests", run: ComponentRegistryTests.run},
      modelCheck("PartNumberKeyTests", PartNumberKeyTests.run),
      {name: "DesignInterfaceTests", run: DesignInterfaceTests.run},
      {name: "ErobActuatorTests", run: ErobActuatorTests.main},
      {name: "HardwareCatalogTests", run: HardwareCatalogTests.run},
      modelCheck("HmiPartsTests", HmiPartsTests.run),
      {name: "JointFastenerTests", run: JointFastenerTests.run},
      {name: "LeadshineServoTests", run: LeadshineServoTests.main},
      modelCheck("ManufacturingRouteTests", ManufacturingRouteTests.run),
      {name: "MemoTests", run: MemoTests.main},
      modelCheck("NutBlockTests", NutBlockTests.run),
      modelCheck("OperatorProfileTests", OperatorProfileTests.run),
      modelCheck("PanelLayoutTests", PanelLayoutTests.run),
      {name: "PendantAttachTests", run: PendantAttachTests.main},
      modelCheck("PendantCompilerTests", PendantCompilerTests.run),
      {name: "PendantDocumentTests", run: PendantDocumentTests.run},
      modelCheck("PendantJogDriverTests", PendantJogDriverTests.run),
      {name: "PendantRecipeTests", run: PendantRecipeTests.main},
      modelCheck("PendantTests", PendantTests.run),
      modelCheck("ProcurementTests", ProcurementTests.run),
      {name: "RepositoryRootTests", run: RepositoryRootTests.main},
      {name: "SceneGroupTests", run: SceneGroupTests.main},
      {name: "SealedScaleTests", run: SealedScaleTests.main},
      {name: "SheetRouterPartsTests", run: SheetRouterPartsTests.main},
      modelCheck("SupplierEnvelopeTests", SupplierEnvelopeTests.run),
      {name: "WayCoverTests", run: WayCoverTests.run},
      {name: "ScrewLinearModuleChecks", run: () -> ScrewLinearModuleChecks.run()},
      {name: "LinearMountAccessTests", run: LinearMountAccessTests.main},
      {name: "LinearMountAssemblyTests", run: LinearMountAssemblyTests.main},
      {name: "PackedCableChainMeshTests", run: PackedCableChainMeshTests.main},
      {name: "LinearMountContactTests", run: LinearMountContactTests.main},
      {name: "LinearMountTests", run: LinearMountTests.main},
      modelCheck("PowerComponentTests", PowerComponentTests.main),
      {name: "CastingAggregateReview", run: () -> aggregateReview(), weight: 2.0},
      {name: "AggregateSourceChecks", run: AggregateSourceChecks.main, weight: 2.0},
      {name: "AggregateWallTests", run: AggregateWallTests.main},
      {name: "InsertAnchorFocused", run: InsertAnchorFocused.main},
      {name: "CastingMoldSurfaceTests", run: CastingMoldSurfaceTests.main},
      {name: "CastingMoldViewTests", run: CastingMoldViewTests.main},
      {name: "CoaxialRecordTests", run: CoaxialRecordTests.main},
      {name: "BoxMoldTests", run: BoxMoldTests.run},
      {name: "DraftGeometryTests", run: DraftGeometryTests.run},
      {name: "DraftedCorePlannerTests", run: DraftedCorePlannerTests.run},
      {name: "FoundationJointDesignTests", run: FoundationJointDesignTests.run},
      {name: "EnvelopeMoldTests", run: EnvelopeMoldTests.main},
      {name: "EpsAccessTests", run: EpsAccessTests.main},
      {name: "FeatureGeometryTests", run: FeatureGeometryTests.main},
      {name: "FoundationDesignTests", run: FoundationDesignTests.main, weight: 2.0},
      {name: "HobberSourceTests", run: HobberSourceTests.main, weight: 2.0},
      {name: "FoundationToolingTests", run: FoundationToolingTests.main, weight: 2.0},
      {name: "LiftingSourceTests", run: LiftingSourceTests.main},
      {name: "MillMoldSuite", run: MillMoldSuite.main, weight: 2.0},
      {name: "MoldSceneTests", run: MoldSceneTests.main, weight: 2.0},
      {name: "NativeMoldKernelTests", run: NativeMoldKernelTests.main},
      {name: "ToolingPresentationTests", run: ToolingPresentationTests.main},
      {name: "ProcessNativeTests", run: ProcessNativeTests.run},
      {name: "ProductionAnchorTests", run: ProductionAnchorTests.main, weight: 2.0},
      {name: "ProposalReplanTests", run: ProposalReplanTests.run},
      {name: "RailSeatTests", run: RailSeatTests.main},
      {name: "RegionCorePlannerTests", run: RegionCorePlannerTests.run},
      {name: "RegionMoldPlannerTests", run: RegionMoldPlannerTests.main},
      {name: "ToolingReleaseTests", run: ToolingReleaseTests.main},
      {name: "SectionContourTests", run: SectionContourTests.main},
      {name: "ShopRecipeTests", run: () -> ShopRecipeTests.run()},
      {name: "WeldingRecipeTests", run: WeldingRecipeTests.main}
    ]);
    if (everything) println("MachineKit core tests passed");
  }
}
