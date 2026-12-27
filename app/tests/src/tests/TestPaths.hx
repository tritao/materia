package tests;

/**
 * Paths for the app tests from the repository root (`RepositoryFiles.root`), wherever the suite was started inside it.
 * Tests whose code writes or reads relative to the working directory run through `fromRepository`, which restores it.
 */
class TestPaths {
  /** The font the editor tests lay text out with. */
  public static function font():String return of("haxeon/packages/ui/assets/fonts/IBMPlexSans-Regular.ttf");

  static var sharedFonts:Null<haxeon.ui.FontCollection>;

  /** A collection holding `font()`, made once and kept for the run, for tests that only need a host to have fonts. */
  public static function hostFonts():haxeon.ui.FontCollection {
    final fonts = sharedFonts;
    if (fonts != null) return fonts;
    final made = haxeon.ui.FontCollection.create();
    made.add(font());
    app.core.hxon.HxonCodeFont.load(made);
    sharedFonts = made;
    return made;
  }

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
    final root = projectkit.scene.RepositoryFiles.root();
    if (root == null)
      throw "The app tests run inside the repository (no materia.workspace.toml above the test program)";
    return root;
  }
}
