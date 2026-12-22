package app;

/** Actual helper failure must preserve stderr when both pipe streams exceed the report limit. */
class ProjectCommandTests {
  public static function child():Int {
    for (_ in 0...350) println("generator progress: ordinary successful intermediate check");
    var error = std.io.Stdio.stderr();
    _ = error.writeText("PRIMARY_GENERATOR_CONSTRAINT: no station covers the required seam\n");
    for (_ in 0...350) _ = error.writeText("candidate rejection details and repeated geometric diagnostics\n");
    _ = error.writeText("FINAL_GENERATOR_STACK\n");
    _ = error.flush();
    return 19;
  }

  public static function run():Void {
    var failure = "";
    var exe = std.process.Environment.executablePath().toString();
    var prog = std.process.Environment.programPath().toString();
    var args = exe == prog ? ["--project-command-fixture"] : [prog, "--project-command-fixture"];
    try MateriaProjectRunner.runCommand(exe, args, "generator fixture") catch (error:Exception) failure =
      '$error';
    if (failure.indexOf("exit code 19") < 0 || failure.indexOf("PRIMARY_GENERATOR_CONSTRAINT") < 0
      || failure.indexOf("FINAL_GENERATOR_STACK") < 0 || failure.indexOf("generator progress") < 0
      || failure.length > 6100)
      throw 'Child failure lost its exit, primary constraint, stack or bounded progress: $failure';
    println("Project command failure: stderr heading/stack and bounded stdout preserved; passed");
  }
}
