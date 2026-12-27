import std.test.Shards;
import std.test.Shards.TestGroup;

/**
 * Sharded machine-tending check runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`).
 *
 * Default runs execute only self-contained checks that require no downloaded vendor CAD, prior
 * study reports, or external `LD_LIBRARY_PATH` MuJoCo libraries. Pass `--physics-checks` (with
 * native simulation libraries on `LD_LIBRARY_PATH`, e.g. via `run_electric_simulation.py`) for
 * MuJoCo adapter checks, `--vendor-audits` for DH-gripper STEP / access-report audits, or select
 * any specific group explicitly with `--only <name>`.
 */
class MachineTendingChecksRunner {
  static function selfContainedChecks():Array<TestGroup> return [
    {name: "TendingPhysicalMassChecks", run: TendingPhysicalMassChecks.main},
    {name: "TendingPresentationChecks", run: TendingPresentationChecks.main},
    {name: "TendingTableChecks", run: TendingTableChecks.main}
  ];

  static function physicsProviderChecks():Array<TestGroup> return [
    {name: "TendingElectricGripperPhysicsChecks", run: TendingElectricGripperPhysicsChecks.main},
    {name: "TendingElectricServoPhysicsChecks", run: TendingElectricServoPhysicsChecks.main}
  ];

  static function vendorAuditChecks(args:Array<String>):Array<TestGroup> return [
    {name: "TendingArmCollisionAudit", run: TendingArmCollisionAudit.main},
    {name: "TendingElectricAccess", run: TendingElectricAccess.main},
    {name: "TendingElectricCollisionAudit", run: () -> TendingElectricCollisionAudit.run([])},
    {name: "TendingElectricCycleReview", run: TendingElectricCycleReview.main},
    {name: "TendingElectricRuntimeChecksMain", run: () -> TendingElectricRuntimeChecksMain.run(args)},
    {name: "TendingElectricPhysicsPlayback", run: TendingElectricPhysicsPlayback.main}
  ];

  public static function main():Void {
    final args = std.process.Environment.arguments();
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
    var runVendorAudits = false;
    var runPhysicsChecks = false;
    var hasExplicitOnly = false;
    final filteredArgs:Array<String> = [];
    for (arg in args) {
      if (arg == "--vendor-audits") {
        runVendorAudits = true;
        continue;
      }
      if (arg == "--physics-checks") {
        runPhysicsChecks = true;
        continue;
      }
      if (arg == "--only" || arg.startsWith("--only=")) hasExplicitOnly = true;
      filteredArgs.push(arg);
    }
    final groups = if (runVendorAudits) {
      vendorAuditChecks(filteredArgs);
    } else if (runPhysicsChecks) {
      physicsProviderChecks();
    } else if (hasExplicitOnly) {
      selfContainedChecks().concat(physicsProviderChecks()).concat(vendorAuditChecks(filteredArgs));
    } else {
      selfContainedChecks();
    };
    Shards.run(groups, filteredArgs);
  }
}
