/** CLI dispatcher for MachineKit BOM scripts (`bom-export`, `bom-lint`, `bom-examples-test`). */
class MachineKitScripts {
  public static function main():Void {
    final args = std.process.Environment.arguments();
    if (args.length == 0) throw "Expected subcommand: bom-export | bom-lint | bom-examples-test";
    final command = args[0];
    final rest = args.slice(1);
    switch command {
      case "bom-export":
        BomExport.run(rest);
      case "bom-lint":
        BomLintReport.run(rest);
      case "bom-examples-test":
        BomExampleTests.run();
      case _:
        throw 'Unknown MachineKit script command "$command" (expected bom-export, bom-lint, or bom-examples-test)';
    }
  }
}
