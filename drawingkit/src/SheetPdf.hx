package drawingkit;

import std.fs.Files;
import std.fs.TempDir;
#if !wasm
import std.process.Command;
#end

/** Host-only adapter. Validate every page before starting the renderer or touching the destination. */
class SheetPdf {
  public static function write(pages:Array<Sheet>, destination:String):Result<Void, String> {
    if (pages.length == 0) return Err("No sheets to export");
    if (!destination.toLowerCase().endsWith(".pdf")) return Err("Choose a PDF filename");
    #if wasm
    return Err("PDF export runs a renderer the browser cannot start; use the desktop editor");
    #else
    final dir = switch TempDir.create("materia-print-") {
      case Ok(value): value;
      case Err(e): return Err('Cannot create print directory: $e');
    }
    defer dir.dispose();
    final script = dir.path.join("print_sheets.py");
    final output = dir.path.join("sheets.pdf");
    final args = ["run", "--no-project", "--script", script.toString(), output.toString()];
    switch Files.writeText(script, Embed.text("../tools/print_sheets.py")) {
      case Err(e): return Err('Cannot prepare PDF renderer: $e');
      case Ok():
    }
    for (i in 0...pages.length) {
      final page = pages[i];
      final svg = switch SheetSvg.render(page) {
        case Ok(text): text;
        case Err(reason): return Err('Sheet #${page.id}: $reason');
      }
      final path = dir.path.join('page-$i.svg');
      switch Files.writeText(path, svg) {
        case Err(e): return Err('Cannot prepare sheet: $e');
        case Ok():
      }
      args.push(path.toString());
    }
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
