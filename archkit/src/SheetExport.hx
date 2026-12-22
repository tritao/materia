package archkit;

import drawingkit.Sheet;
import drawingkit.SheetPdf;

class SheetExport {
  /** A null ID issues the complete drawing set in document order. */
  public static function pdf(plan:Plan, id:Null<String>, path:String):Result<Void, String> {
    final pages:Array<Sheet> = [];
    if (id != null) pages.push(try Sheets.compose(plan, id));
    else for (s in plan.binding.value.sheet) pages.push(try Sheets.compose(plan, s.header.id ?? ""));
    return SheetPdf.write(pages, path);
  }
}
