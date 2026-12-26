package drawingkit;

import std.fs.Files;
import std.fs.TempDir;
#if !wasm
import std.process.Command;
#end

/** Host-only adapter that writes PDF/A, the archive format permit offices ask for. Validate every page before starting the renderer or touching the destination. */
class SheetPdf {
  public static function write(pages:Array<Sheet>, destination:String, ?names:Array<String>):Result<Void, String> {
    if (pages.length == 0) return Err("No sheets to export");
    if (names != null && names.length != pages.length) return Err("Each sheet needs a PDF filename");
    final extension = names == null ? ".pdf" : ".zip";
    if (!destination.toLowerCase().endsWith(extension)) return Err('Choose a filename ending in $extension');
    #if wasm
    return Err("PDF export runs a renderer the browser cannot start; use the desktop editor");
    #else
    final dir = switch TempDir.create("materia-print-") {
      case Ok(value): value;
      case Err(e): return Err('Cannot create print directory: $e');
    }
    defer dir.dispose();
    final script = dir.path.join("print_sheets.py");
    final output = dir.path.join("sheets" + extension);
    final font = dir.path.join("LiberationSans-Regular.ttf");
    final args = ["run", "--no-project", "--script", script.toString(), "--font", font.toString(), output.toString()];
    if (Files.writeText(script, Embed.text("../tools/print_sheets.py")) is Err(e)) {
      return Err('Cannot prepare PDF renderer: $e');
    }
    switch std.encoding.Base64.decode(Embed.text("../assets/LiberationSans-Regular.ttf.base64")) {
      case Err(e): return Err('Cannot read the embedded font: $e');
      case Ok(data): if (Files.write(font, data) is Err(e)) return Err('Cannot prepare the PDF font: $e');
    }
    for (i in 0...pages.length) {
      final page = pages[i];
      final svg = switch SheetSvg.render(page) {
        case Ok(text): text;
        case Err(reason): return Err('Sheet #${page.id}: $reason');
      }
      final path = dir.path.join('page-$i.svg');
      if (Files.writeText(path, svg) is Err(e)) {
        return Err('Cannot prepare sheet: $e');
      }
      args.push(path.toString());
    }
    if (names != null) for (name in names) args.push("--name=" + name);
    switch new Command("uv").args(args).directory(dir.path).output(60) {
      case Err(e): return Err('PDF export needs uv on PATH: $e');
      case Ok(process):
        if (!process.succeeded()) return Err("PDF renderer failed: " + process.stderrText().trim());
    }
    final bytes = switch Files.read(output) {
      case Ok(value): value;
      case Err(e): return Err('Cannot read PDF: $e');
    }
    return switch Files.writeAtomic(destination, bytes) {
      case Ok(): Ok();
      case Err(e): Err('Cannot save PDF: $e');
    }
    #end
  }
}
