import std.test.Shards;

/** Sharded machine-tending check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class MachineTendingChecksRunner {
  public static function main():Void {
    var args = std.process.Environment.arguments();
    if (args.length > 0 && !args[0].startsWith("--")) {
      switch args[0] {
        case "electric-runtime-checks":
          TendingElectricRuntimeChecksMain.run(args.slice(1));
          return;
        case "electric-audit":
          TendingElectricCollisionAudit.run(args.slice(1));
          return;
        default:
      }
    }
    Shards.run([
      {name: "TendingArmCollisionAudit", run: TendingArmCollisionAudit.main},
      {name: "TendingElectricAccess", run: TendingElectricAccess.main},
      {name: "TendingElectricCollisionAudit", run: () -> TendingElectricCollisionAudit.run([])},
      {name: "TendingElectricCycleReview", run: TendingElectricCycleReview.main},
      {name: "TendingElectricGripperPhysicsChecks", run: TendingElectricGripperPhysicsChecks.main},
      {name: "TendingPhysicalMassChecks", run: TendingPhysicalMassChecks.main},
      {
        name: "TendingElectricRuntimeChecksMain",
        run: () -> TendingElectricRuntimeChecksMain.run(std.process.Environment.arguments())
      },
      {name: "TendingElectricServoPhysicsChecks", run: TendingElectricServoPhysicsChecks.main},
      {name: "TendingElectricPhysicsPlayback", run: TendingElectricPhysicsPlayback.main},
      {name: "TendingPresentationChecks", run: TendingPresentationChecks.main},
      {name: "TendingTableChecks", run: TendingTableChecks.main}
    ]);
  }
}
