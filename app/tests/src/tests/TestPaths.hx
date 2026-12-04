package tests;

import sys.FileSystem;

/**
 * Paths for the app tests from the repository root (`RepositoryFiles.root`), wherever the suite was started inside it.
 * Tests whose code writes or reads relative to the working directory run through `fromRepository`, which restores it.
 */
class TestPaths {
  /** The font the editor tests lay text out with. */
  public static function font():String return of("haxeon/packages/ui/assets/fonts/IBMPlexSans-Regular.ttf");

  /** `relative` (from the repository root) as a path that opens from any working directory. */
  public static function of(relative:String):String return repository() + "/" + relative;

  /** Runs `body` from the repository root and restores the working directory afterwards, also when `body` throws. */
  public static function fromRepository(body:Void->Void):Void {
    var started = Sys.getCwd();
    Sys.setCwd(repository());
    try {
      body();
    } catch (error:Dynamic) {
      Sys.setCwd(started);
      throw error;
    }
    Sys.setCwd(started);
  }

  public static function repository():String {
    var root = app.RepositoryFiles.root();
    if (root == null) throw "The app tests run inside the repository (no materia.workspace.json above the test program)";
    return root;
  }
}
