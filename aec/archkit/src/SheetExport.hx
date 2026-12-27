package archkit;

import drawingkit.Sheet;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;

/** Keep the exact pages reviewed by the user until the file chooser returns. */
class SheetReview {
  public final errors:Array<String> = [];
  public final warnings:Array<String> = [];
  public final pages:Array<Sheet> = [];
  public final all:Bool;
  public final names:Array<String> = [];
  public final batch:Bool;

  public function new(all:Bool, batch:Bool) {
    this.all = all;
    this.batch = batch;
  }

  public function write(path:String):Result<Void, String> {
    if (errors.length > 0) return Err(errors.join("\n"));
    return SheetPdf.write(pages, path, batch ? names : null);
  }
}

class SheetExport {
  /** A null ID issues the complete drawing set in document order. */
  public static function review(plan:Plan, id:Null<String>, ?selection:Array<String>,
      ?framing:FramingExtension):SheetReview {
    final report = new SheetReview(id == null && selection == null, selection != null);
    if (selection != null) {
      if (selection.length == 0) report.errors.push("Select at least one sheet");
      for (item in selection) {
        if (!plan.binding.value.sheet.exists(s -> s.header.id == item))
          report.errors.push('Unknown sheet #$item');
      }
      if (report.errors.length > 0) return report;
    }
    for (s in plan.binding.value.sheet) {
      final key = s.header.id ?? "";
      if (selection != null ? !selection.contains(key) : id != null && id != key) continue;
      final prefix = s.number + " · ";
      final missing:Array<String> = [];
      if (s.header.labels[0].trim() == "New sheet") missing.push("title");
      if (s.status.trim() == "") missing.push("status");
      if (s.drawnBy.trim() == "") missing.push("drawn by");
      if (s.checkedBy.trim() == "") missing.push("checked by");
      if (s.revision.length == 0) missing.push("revision");
      if (missing.length > 0) report.warnings.push(prefix + "Missing " + missing.join(", "));
      if (s.viewport.length == 0) report.warnings.push(prefix + "No views placed");
      switch Sheets.compose(plan, key, null, framing) {
        case Err(reason): report.errors.push(prefix + reason);
        case Ok(page):
          report.pages.push(page);
          if (report.batch) {
            final revision = s.revision.length == 0 ? "" : " - " + s.revision[s.revision.length - 1].header.labels[0];
            report.names.push(s.number + " - " + s.header.labels[0] + revision);
          }
          function label(view:String):String {
            final v = s.viewport.find(item -> item.header.id == view);
            if (v != null) return '${v.header.labels[0]} (#$view)';
            final d = s.detail.find(item -> item.header.id == view);
            return d == null ? '#$view' : 'Detail ${d.header.labels[0]} (#$view)';
          }
          for (issue in page.problems(label)) report.errors.push(prefix + issue);
      }
    }
    if (report.pages.length == 0 && report.errors.length == 0)
      report.errors.push(id == null ? "No sheets to export" : 'Unknown sheet #$id');
    return report;
  }

  public static function pdf(plan:Plan, id:Null<String>, path:String, ?framing:FramingExtension):Result<Void, String>
    return review(plan, id, null, framing).write(path);

  /** Composes sheet `id` and renders it as AutoCAD R12 (`AC1009`) ASCII DXF text. */
  public static function dxfText(plan:Plan, id:String, ?framing:FramingExtension):Result<String, String> {
    final report = review(plan, id, null, framing);
    if (report.errors.length > 0) return Err(report.errors.join("\n"));
    if (report.pages.length != 1) return Err('Unknown sheet #$id');
    return SheetDxf.render(report.pages[0]);
  }

  /** Composes sheet `id` and writes AutoCAD R12 (`AC1009`) ASCII DXF to `path`. */
  public static function dxf(plan:Plan, id:String, path:String, ?framing:FramingExtension):Result<Void, String> {
    final report = review(plan, id, null, framing);
    if (report.errors.length > 0) return Err(report.errors.join("\n"));
    if (report.pages.length != 1) return Err('Unknown sheet #$id');
    return SheetDxf.write(report.pages[0], path);
  }
}
