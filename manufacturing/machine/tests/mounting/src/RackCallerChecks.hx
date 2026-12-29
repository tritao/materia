/** Run existing shared-builder regressions in separate guarded processes. */
class RackCallerChecks {
  public static function main():Void {
    final args = std.process.Environment.arguments();
    run(args.length == 0 ? "gantry" : args[0]);
  }

  public static function run(mode:String = "gantry"):Void {
    switch (mode) {
      case "gantry":
        GantryChecks.run();
      case "track":
        LinearTrackCheck.run();
      case _:
        throw "Choose gantry or track caller regressions";
    }
    println("Required-mount caller regressions pass");
  }
}
