import std.test.Shards;

/** Sharded bench-mill check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class BenchMillChecksRunner {
  public static function main():Void {
    Shards.run([
      {name: "MillAxisSizing", run: MillAxisSizing.main},
      {name: "MillCapacityStudy", run: MillCapacityStudy.main},
      {name: "DrillTapAtcChecks", run: DrillTapAtcChecks.main},
      {name: "DrillTapAxisSizing", run: DrillTapAxisSizing.main},
      {name: "DrillTapBom", run: DrillTapBom.main},
      {name: "DrillTapEnclosure", run: DrillTapEnclosure.main},
      {name: "DrillTapErrorBudget", run: DrillTapErrorBudget.main},
      {name: "DrillTapHousingCut", run: DrillTapHousingCut.main},
      {name: "DrillTapHousingProgram", run: DrillTapHousingProgram.main},
      {name: "DrillTapProcessPlan", run: DrillTapProcessPlan.main},
      {name: "DrillTapServices", run: DrillTapServices.main},
      {name: "DrillTapStudy", run: DrillTapStudy.main},
      {name: "MillFabricationPreview", run: MillFabricationPreview.main},
      {name: "MillFemChecks", run: MillFemChecks.main},
      {name: "MillFemExport", run: MillFemExport.main},
      {name: "MillFrameChecks", run: MillFrameChecks.main},
      {name: "MillFramePreview", run: MillFramePreview.main},
      {name: "MillFramedCoverChecks", run: MillFramedCoverChecks.main},
      {name: "ReferenceHousingChecks", run: ReferenceHousingChecks.main},
      {name: "MillMachiningChecks", run: MillMachiningChecks.main},
      {name: "MillMotorPreviewChecks", run: MillMotorPreviewChecks.main},
      {name: "MillMotorStudyChecks", run: MillMotorStudyChecks.main},
      {name: "MillScrewDrivePlacementChecks", run: MillScrewDrivePlacementChecks.main},
      {name: "MillServiceChecks", run: MillServiceChecks.main},
      {name: "MillSpindleChecks", run: MillSpindleChecks.main},
      {name: "MillMoldPreview", run: MillMoldPreview.main},
      {name: "MillVisualDetailChecks", run: MillVisualDetailChecks.main},
      {name: "MillWayCoverChecks", run: MillWayCoverChecks.main},
      {name: "MillWorkholdingChecks", run: MillWorkholdingChecks.main},
      {name: "MillXYStageChecks", run: MillXYStageChecks.main},
      {name: "MillYServoChecks", run: MillYServoChecks.main},
      {name: "MillZAxisChecks", run: MillZAxisChecks.main}
    ]);
  }
}
