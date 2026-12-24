import materia.project.LaunchPaths;

/** Command-line paths mean the directory the user started from, not the directory `haxeon run` gives the program. */
class LaunchPathsTests {
  static var assertions = 0;

  static function same(actual:String, expected:String, message:String):Void {
    assertions++;
    if (actual != expected) throw message + ": " + actual + " vs " + expected;
  }

  public static function run():Int {
    assertions = 0;
    var saved = std.process.Environment.variable(LaunchPaths.variable);
    var home = std.fs.Files.workingDirectory().toString();
    try {
      std.process.Environment.setVariable(LaunchPaths.variable, "/work/repo");
      same(LaunchPaths.invokedFrom(), "/work/repo", "the start directory comes from HAXEON_INVOKED_FROM");
      same(LaunchPaths.resolve("manufacturing/machinekit/examples/hobber/materia.project.hxon"),
        "/work/repo/manufacturing/machinekit/examples/hobber/materia.project.hxon",
        "a relative path is taken from the start directory");
      same(LaunchPaths.resolve("./a/../b/project.json"), "/work/repo/b/project.json", "dots are folded");
      same(LaunchPaths.resolve("/abs/project.json"), "/abs/project.json", "an absolute path is left alone");
      same(LaunchPaths.resolve("dir/"), "/work/repo/dir", "a trailing slash is dropped");
      same(LaunchPaths.resolve(""), "", "an empty path stays empty");
      same(LaunchPaths.resolve(null), "", "a null path becomes empty, never null");

      // Unset or empty: the working directory is the start directory.
      std.process.Environment.setVariable(LaunchPaths.variable, "");
      same(LaunchPaths.invokedFrom(), std.fs.Files.workingDirectory().toString(),
        "an empty variable means the working directory");
      same(LaunchPaths.resolve("x.json"),
        LaunchPaths.resolve(std.fs.Files.workingDirectory().toString() + "/x.json"),
        "so relative paths are taken from it");

      // A path that does not exist still resolves, so the message can name it (it used to print "null").
      std.process.Environment.setVariable(LaunchPaths.variable, "/work/repo");
      var missing = LaunchPaths.existing("machines/flexspline-hobber/materia.project.hxon");
      same(missing,
        "/work/repo/machines/flexspline-hobber/materia.project.hxon",
        "a missing project file is named by its resolved path");
      assertions++;
      if (missing == null) throw "existing never returns null";

      // A path that exists is returned as its real path, found from the start directory rather than the working directory.
      var tmp = std.process.Environment.variable("TMPDIR");
      if (tmp == null || tmp == "") tmp = "/tmp";
      var start = tmp + "/materia-launchpaths-test-" + std.process.Environment.id();
      var elsewhere = start + "/project-dir";
      std.fs.Files.createDirectory(start).unwrap();
      std.fs.Files.createDirectory(elsewhere).unwrap();
      std.fs.Files.writeText(start + "/p.json", "{}").unwrap();
      std.process.Environment.setVariable(LaunchPaths.variable, start);
      std.fs.Files.setWorkingDirectory(elsewhere).unwrap();
      same(LaunchPaths.existing("p.json"),
        std.fs.Files.canonical(start + "/p.json").unwrap().toString(),
        "an existing file is found from the start directory, not the working directory");
      assertions++;
      if (std.fs.Files.metadata("p.json").isOk())
        throw "the working directory must not hold the file for this to prove anything";
    } catch (error:Exception) {
      std.fs.Files.setWorkingDirectory(home).unwrap();
      std.process.Environment.setVariable(LaunchPaths.variable, saved == null ? "" : saved);
      throw error;
    }
    std.fs.Files.setWorkingDirectory(home).unwrap();
    std.process.Environment.setVariable(LaunchPaths.variable, saved == null ? "" : saved);
    return assertions;
  }
}
