import std.test.Shards;

/** Sharded reference-arms check and preview runner (`--shard I/N`, `--only A,B*`, `--list`, `--keep-going`). */
class ReferenceArmsChecksRunner {
  public static function main():Void {
    Shards.run([
      {name: "FixtureExport", run: FixtureExport.main},
      {name: "WristCableQualification", run: WristCableQualification.main},
      {name: "WristGeometryInspection", run: WristGeometryInspection.main},
      {name: "WristInterfaceChecks", run: WristInterfaceChecks.main},
      {name: "WristPlugCandidate", run: WristPlugCandidate.main},
      {name: "WristRightAngleCandidate", run: WristRightAngleCandidate.main}
    ]);
  }
}
