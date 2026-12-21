import std.test.Shards;

/** Sharded supplier-fasteners check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class SupplierFastenersChecks {
  public static function main():Void {
    Shards.run([
      {name: "RbkAxisConnectionChecks", run: RbkAxisConnectionChecks.main},
      {name: "SupplierCadCheck", run: SupplierCadCheck.main},
      {name: "ConfigurableAxisChecks", run: ConfigurableAxisChecks.main},
      {name: "HzMotionCadAudit", run: HzMotionCadAudit.main},
      {name: "HzMotionChecks", run: HzMotionChecks.main},
      {name: "SupplierFasteners", run: SupplierFasteners.main},
      {name: "MotorMountChecks", run: MotorMountChecks.main},
      {name: "OpenBuildsMotorChecks", run: OpenBuildsMotorChecks.main},
      {name: "ProfileRecipeChecks", run: ProfileRecipeChecks.main},
      {name: "RbkMountChecks", run: RbkMountChecks.main},
      {name: "RbkSfuAxisPreview", run: RbkSfuAxisPreview.main},
      {name: "RbkSfuAxisChecks", run: RbkSfuAxisChecks.main},
      {name: "SupportedSfu20AxisChecks", run: SupportedSfu20AxisChecks.main},
      {name: "SlotHardwareChecks", run: SlotHardwareChecks.main},
      {name: "SourcingChecks", run: SourcingChecks.main},
      {name: "StepperOnlineMotorChecks", run: StepperOnlineMotorChecks.main},
      {name: "VallderCatalogAxisChecks", run: VallderCatalogAxisChecks.main}
    ]);
  }
}
