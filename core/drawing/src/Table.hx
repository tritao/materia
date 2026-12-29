package materia.drawing;

import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.PaperContent;

/** A paper-space table. All fragments share column widths, repeat the title
    and headings, and put the optional totals on the final fragment only. */
class Table {
  static inline final titleHeight = 9.0;
  static inline final rowHeight = 7.0;

  public static function layout(title:String, headings:Array<String>, rows:Array<Array<String>>,
      ?footer:Array<String>, ?maxHeight:Float, compact:Bool = false):Result<Array<PaperContent>, String> {
    if (headings.length == 0) return Err("A table needs columns");
    final widths = [for (_ in headings) compact ? 13.0 : 18.0];
    final padding = compact ? 3.0 : 5.0;
    function measure(cells:Array<String>):Bool {
      if (cells.length != widths.length) return false;
      for (i in 0...cells.length) widths[i] = Math.max(widths[i], padding + cells[i].codePointCount() * 2.1);
      return true;
    }
    _ = measure(headings);
    for (row in rows) {
      if (!measure(row)) return Err("Table row does not match the headings");
    }
    if (footer != null && !measure(footer)) return Err("Table footer does not match the headings");
    var width = 0.0;
    for (span in widths) width += span;
    final limit = maxHeight ?? (titleHeight + rowHeight * (rows.length + 2));
    if (!Math.isFinite(limit) || limit < titleHeight + rowHeight) return Err("Table headings do not fit");
    final capacity = Math.floor((limit - titleHeight) / rowHeight) - 1;
    final extra = footer == null ? 0 : 1;
    if (capacity < extra + (rows.length == 0 ? 0 : 1)) return Err("Table needs more space for rows");
    final count = rows.length == 0 ? 1 : Math.ceil((rows.length + extra) / capacity);
    final fullWidth = Math.max(width, 6 + (title.codePointCount() + (count > 1 ? 14 : 0)) * 2.7);
    widths[0] += fullWidth - width;
    final pages:Array<PaperContent> = [];
    var start = 0;
    for (index in 0...count) {
      final last = index == count - 1;
      // Leave at least one data row with the footer.
      final end = last ? rows.length : (Math.min(rows.length - 1, start + capacity)).toInt();
      final height = titleHeight + rowHeight * (1 + end - start + (last ? extra : 0));
      final marks:Array<Mark> = [];
      marks.push(Box(0, 0, fullWidth, titleHeight, Sheet.accent, 0.2));
      final suffix = count == 1 ? "" : "   " + (index + 1) + " / " + count;
      marks.push(Label(fullWidth / 2, titleHeight / 2, title + suffix, 3.3, "#ffffff"));
      var y = titleHeight;
      function line(cells:Array<String>, fill:String, ink:String):Void {
        marks.push(Box(0, y, fullWidth, rowHeight, fill, 0.14));
        var x = 0.0;
        for (i in 0...cells.length) {
          if (i > 0) marks.push(Line(x, y, x, y + rowHeight, Sheet.dark, 0.12));
          marks.push(Label(x + widths[i] / 2, y + rowHeight / 2, cells[i], 2.65, ink));
          x += widths[i];
        }
        y += rowHeight;
      }
      line(headings, "#dbe9ed", Sheet.dark);
      for (i in start...end) line(rows[i], i % 2 == 0 ? "#ffffff" : "#f1f6f7", Sheet.dark);
      if (last && footer != null) line(footer, "#dbe9ed", Sheet.accent);
      pages.push(PaperContent(fullWidth, height, marks));
      start = end;
    }
    return Ok(pages);
  }
}
