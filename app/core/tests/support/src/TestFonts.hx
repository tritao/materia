package app.core.testing;

import app.core.hxon.HxonCodeFont;
import haxeon.ui.FontCollection;
import materia.project.scene.RepositoryFiles;
import std.thread.Once;

/** The fonts that UI tests lay text out with. */
class TestFonts {
  static final SHARED = Once<FontCollection>();

  /** The font file of the editor's text. */
  public static function text():String
    return RepositoryFiles.resolve("haxeon/packages/ui/assets/fonts/IBMPlexSans-Regular.ttf");

  /** A collection holding `text()` and the code font, made once and kept for the run, for tests that only need a host to have fonts. */
  @:borrowed public static function host():FontCollection return SHARED.get(() -> {
    final made = FontCollection.create();
    made.add(text());
    HxonCodeFont.load(made);
    return made;
  });
}
