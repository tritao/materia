package app;

/** Actual helper failure must preserve stderr when both pipe streams exceed the report limit. */
class ProjectCommandTests {
  public static function child():Int {
    for (_ in 0...350) Sys.println("generator progress: ordinary successful intermediate check");
    var error = Sys.stderr();
    error.writeString("PRIMARY_GENERATOR_CONSTRAINT: no station covers the required seam\n");
    for (_ in 0...350) error.writeString("candidate rejection details and repeated geometric diagnostics\n");
    error.writeString("FINAL_GENERATOR_STACK\n");
    error.flush();
    return 19;
  }

  public static function run():Void {
    var failure = "";
    var exe = Sys.executablePath();
    var prog = Sys.programPath();
    var args = exe == prog ? ["--project-command-fixture"] : [prog, "--project-command-fixture"];
    try MateriaProjectRunner.runCommand(exe, args, "generator fixture") catch (error:Dynamic) failure =
      Std.string(error);
    if (failure.indexOf("exit code 19") < 0 || failure.indexOf("PRIMARY_GENERATOR_CONSTRAINT") < 0
      || failure.indexOf("FINAL_GENERATOR_STACK") < 0 || failure.indexOf("generator progress") < 0
      || failure.length > 6100)
      throw 'Child failure lost its exit, primary constraint, stack or bounded progress: $failure';
    Sys.println("Project command failure: stderr heading/stack and bounded stdout preserved; passed");
  }
}
