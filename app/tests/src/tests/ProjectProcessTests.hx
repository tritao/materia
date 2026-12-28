package tests;

import app.headless.MateriaProjectRunner;

/** Real child exit statuses must retain diagnostics and distinguish a signal from a compiler error. */
class ProjectProcessTests {
  public static function run():Void {
    if (std.process.Environment.operatingSystem() == std.process.OperatingSystem.Windows) return;
    expect("printf 'compiler diagnostic' >&2; exit 7", "exit code 7", "compiler diagnostic");
    expect("kill -TERM $$", "signal 15 (SIGTERM)", null);
    expect("kill -KILL $$", "signal 9 (SIGKILL)", null);
    println("Project child process diagnostics passed");
  }

  static function expect(script:String, status:String, diagnostic:Null<String>):Void {
    var failure:Null<String> = null;
    try MateriaProjectRunner.runCommand("/bin/sh",
      ["-c", script], "Project compiler") catch (error:Exception) failure = '$error';
    if (failure == null || !failure.contains(status)
      || (diagnostic != null && !failure.contains(diagnostic))) {
      throw 'Incorrect child process diagnostic: $failure';
    }
  }
}
