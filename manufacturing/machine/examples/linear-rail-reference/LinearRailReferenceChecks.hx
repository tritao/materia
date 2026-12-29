import std.test.Shards;

/** Sharded linear-rail-reference check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class LinearRailReferenceChecks {
  public static function main():Void {
    Shards.run([
      {name: "HgReferenceAudit", run: HgReferenceAudit.main},
      {name: "HgFamilyChecks", run: HgFamilyChecks.main},
      {name: "RailReferenceChecks", run: RailReferenceChecks.main},
      {name: "HybridMillPreview", run: HybridMillPreview.main},
      {name: "SfuFamilyChecks", run: SfuFamilyChecks.main},
      {name: "Sfu20SeatAudit", run: Sfu20SeatAudit.main},
      {name: "SupportFamilyChecks", run: SupportFamilyChecks.main}
    ]);
  }
}
