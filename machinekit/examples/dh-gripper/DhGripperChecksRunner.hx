import std.test.Shards;

/** Sharded dh-gripper check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class DhGripperChecksRunner {
  public static function main():Void {
    Shards.run([
      {name: "DhDualToolPreview", run: DhDualToolPreview.main},
      {name: "DhExpertRouteAudit", run: DhExpertRouteAudit.main},
      {name: "DhExpertToolPreview", run: DhExpertToolPreview.main},
      {name: "ManufacturingVariantChecks", run: ManufacturingVariantChecks.main}
    ]);
  }
}
