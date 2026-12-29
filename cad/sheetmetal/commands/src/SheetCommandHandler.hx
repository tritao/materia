package materia.cad.sheetmetal.commands;

import haxeon.mcp.CommandError;
import materia.cad.parametric.DocumentHxon;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.sheetmetal.commands.SheetCommandService;
import materia.spatial.Radians;
import std.bytes.Bytes;
import std.fs.Files;

/** Sheet-metal command handler operating on whichever `.part.hxon` document the host CAD session has open. */
class SheetCommandHandler implements SheetCommandService {
  final currentDocument:() -> Null<DocumentHxon>;

  public function new(escaping currentDocument:() -> Null<DocumentHxon>) {
    this.currentDocument = currentDocument;
  }

  function requireDocument():Result<DocumentHxon, CommandError> {
    final active = currentDocument();
    return active == null
      ? Err(CommandError("no_document", "No .part.hxon document is open; call cad.open_hxon first")) : Ok(active);
  }

  public function inspectSheetFlat():Result<SheetFlatInspection, CommandError> {
    final active = try requireDocument();
    final feat = SheetHxon.sheetFeature(active);
    if (feat == null) return Ok(SheetFlatInspection(false, null, []));
    final flat = FlatPattern.of(feat.sheet());
    final bends:Array<SheetBendInfo> = [
      for (b in flat.bends()) SheetBendInfo(b.id, b.up() ? "up" : "down",
        Radians.of(b.angle).toDegrees().value, b.innerRadius, b.allowance, b.length())
    ];
    return Ok(SheetFlatInspection(true, feat.sheet().material?.id, bends));
  }

  public function exportSheetFlat(request:ExportSheetFlatRequest):Result<ExportedSheetFile, CommandError> {
    final active = try requireDocument();
    if (SheetHxon.sheetFeature(active) == null)
      return Err(CommandError("not_sheet_metal", "The open part has no sheet-metal output feature"));
    if (!request.overwrite && Files.metadata(request.path).isOk()) {
      return Err(CommandError("file_exists", 'There is already a file at "${request.path}"',
        "Set overwrite to replace it"));
    }
    final isSvg = request.path.toLowerCase().endsWith(".svg");
    final text = try {
      SheetHxon.exportFlat(active, isSvg);
    } catch (error:Exception) {
      return Err(CommandError("export_failed", error.message));
    };
    final bytes = Bytes.ofString(text);
    try (request.overwrite ? Files.writeAtomic(request.path, bytes) : Files.create(request.path, bytes))
      .mapErr(error -> switch error {
        case AlreadyExists: CommandError("file_exists", 'There is already a file at "${request.path}"',
          "Set overwrite to replace it");
        case _: CommandError("export_failed", 'Cannot write ${request.path}: $error');
      });
    return Ok(ExportedSheetFile(request.path));
  }
}
