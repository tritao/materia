package app.core.hxon;

import haxeon.canvas.FontCollection.FontFamily;
import haxeon.ui.FontCollection;

/** Registers the embedded monospace source font used by HXON code views. */
class HxonCodeFont {
  /** Register the source font explicitly so platform fallbacks cannot substitute a proportional face. */
  public static function load(fonts:FontCollection):Void
    switch std.encoding.Base64.decode(Embed.text("../../assets/fonts/LiberationMono-Regular.ttf.base64")) {
      case Ok(data): fonts.addData("Liberation Mono", data, FontFamily.Monospace);
      case Err(error): throw Exception('The embedded source font is not Base64: $error');
    }
}
