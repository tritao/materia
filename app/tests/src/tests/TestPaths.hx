package tests;

import app.core.testing.TestFonts;

/**
 * Paths for the app tests from the repository root (`RepositoryFiles.root`), wherever the suite was started inside it.
 * Tests whose code writes or reads relative to the working directory run through `fromRepository`, which restores it.
 */
class TestPaths {
  /** The font the editor tests lay text out with. */
  public static function font():String return TestFonts.text();

  /** The run's shared fonts, for tests that only need a host to have some. */
  @:borrowed public static function hostFonts():haxeon.ui.FontCollection return TestFonts.host();

  /** `relative` (from the repository root) as a path that opens from any working directory. */
  public static function of(relative:String):String return repository() + "/" + relative;

  /** Runs `body` from the repository root and restores the working directory afterwards, also when `body` throws. */
  public static function fromRepository(body:() -> Void):Void {
    final started = std.fs.Files.workingDirectory().toString();
    std.fs.Files.setWorkingDirectory(repository()).unwrap();
    try {
      body();
    } catch (error:Exception) {
      std.fs.Files.setWorkingDirectory(started).unwrap();
      throw error;
    }
    std.fs.Files.setWorkingDirectory(started).unwrap();
  }

  public static function repository():String {
    final root = materia.project.scene.RepositoryFiles.root();
    if (root == null)
      throw "The app tests run inside the repository (no materia.workspace.toml above the test program)";
    return root;
  }
}
