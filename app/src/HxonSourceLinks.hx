package app;

import app.HxonCodePanel.HxonCodeState;
import std.bytes.Bytes;
import std.document.Block;
import std.document.Document;

/** Resolved HXON source span for an authored block (main document or imported file). */
struct HxonSourceLocation implements Equatable {
  public final blockId:String;
  public final kind:String;
  public final label:String;
  public final file:String;
  public final imported:Bool;
  public final line:Int;
  public final column:Int;
  public final endLine:Int;
  public final endColumn:Int;
  public final startByte:Int;
  public final endByte:Int;

  public function fileName():String {
    if (file == "") return "";
    final normalized = file.replace("\\", "/");
    return normalized.splitOnceLast("/")?.after ?? normalized;
  }

  public function describe():String {
    final name = fileName();
    final loc = name == "" ? '$line:$column' : '$name:$line:$column';
    return '#$blockId ($loc)';
  }
}

/**
 * Shared HXON `#id` <-> source span lookup utilities across all HXON document kinds
 * (`Building`, `Site`, `.part.hxon`, and `.assembly.hxon`).
 */
class HxonSourceLinks {
  /** Normalize a raw `#id` token or plain block ID by trimming whitespace and stripping any leading `#`. */
  public static function normalizeId(rawId:String):String return rawId.trim().removePrefix("#");

  /** Convert a parsed `std.document.Block` inside `doc` into a `HxonSourceLocation`. */
  public static function locationOfBlock(doc:Document, block:Block, ?fallbackPath:String,
      fallbackId:String = ""):HxonSourceLocation {
    final range = block.range();
    final from = range.from();
    final to = range.to();
    final imported = doc.files.length > 0 && block.file != doc.files[0];
    final file = block.file.path != "" ? block.file.path : (imported ? "" : (fallbackPath ?? ""));
    final label = block.labels.length > 0 ? block.labels[0] : "";
    return new HxonSourceLocation(block.id ?? fallbackId, block.kind, label, file, imported, from.line, from.column,
      to.line, to.column, range.start, range.end);
  }

  /**
   * Resolve exact HXON source location (`file`, `line`, `column`, `blockId`) for `#id` in `doc`
   * (covering both the main file and any imported files).
   */
  public static function sourceLocation(doc:Document, id:String, ?fallbackPath:String):Null<HxonSourceLocation> {
    final clean = normalizeId(id);
    if (clean == "") return null;
    final block = doc.byId(clean);
    if (block == null) return null;
    return locationOfBlock(doc, block, fallbackPath, clean);
  }

  /**
   * Resolve exact HXON source location for `#id` directly from raw HXON `source` text.
   * Parses via `std.document.Document.parse` first and falls back to the tolerant `HxonCodeIndex`
   * scanner when `source` is an incomplete draft.
   */
  public static function sourceLocationInText(source:String, id:String, ?filePath:String):Null<HxonSourceLocation> {
    final clean = normalizeId(id);
    if (clean == "") return null;
    return switch Document.parse(source) {
      case Ok(doc):
        sourceLocation(doc, clean, filePath);
      case Err(_):
        final index = new HxonCodeIndex(source);
        final block = index.definition(clean);
        if (block == null) return null;
        final line = HxonCodeState.lineAtOffset(source, block.header.start);
        final column = block.header.start - HxonCodeState.offsetAtLine(source, line) + 1;
        final endOffset = block.end.min(source.codePointCount());
        final endLine = HxonCodeState.lineAtOffset(source, endOffset);
        final endColumn = endOffset - HxonCodeState.offsetAtLine(source, endLine) + 1;
        final startByte = index.byteOffset(block.header.start);
        final endByte = index.byteOffset(endOffset);
        new HxonSourceLocation(clean, block.header.text, block.label, filePath ?? "", false, line, column, endLine,
          endColumn, startByte, endByte);
    };
  }

  /**
   * Reverse lookup: authored block `#id` (without `#`) covering 1-based `line` in `doc`'s main file, or null.
   * Walks nested blocks to find the innermost authored block with an explicit `#id`.
   */
  public static function blockIdAtLine(doc:Document, line:Int):Null<String> {
    if (line < 1 || doc.files.length == 0) return null;
    final mainFile = doc.files[0];
    final atByte = firstNonSpaceByteAtLine(mainFile.text, line);
    if (atByte == null) return null;
    function walk(blocks:Array<Block>, inheritedId:Null<String>):Null<String> {
      for (block in blocks) {
        if (block.file == mainFile) {
          final range = block.range();
          if (range.start <= atByte && atByte < range.end) {
            final nextId = block.id != null && block.id != "" ? block.id : inheritedId;
            final deeper = walk(block.children, nextId);
            return deeper ?? nextId;
          }
        } else {
          final deeper = walk(block.children, inheritedId);
          if (deeper != null) return deeper;
        }
      }
      return null;
    }
    return walk(doc.roots, null);
  }

  /**
   * Reverse lookup: authored block `#id` (without `#`) covering 1-based `line` in raw HXON `source` text, or null.
   * Parses via `std.document.Document.parse` first and falls back to `HxonCodeIndex` on incomplete drafts.
   */
  public static function blockIdAtLineInText(source:String, line:Int):Null<String> {
    if (line < 1) return null;
    return switch Document.parse(source) {
      case Ok(doc):
        blockIdAtLine(doc, line);
      case Err(_):
        final at = HxonCodeState.firstNonSpaceAtLine(source, line);
        if (at == null) return null;
        var block = new HxonCodeIndex(source).blockAt(at);
        while (block != null) {
          final token = block.id;
          if (token != null) return token.text.removePrefix("#");
          block = block.parent;
        }
        null;
    };
  }

  /** All authored block `#id` values (without `#`) in pre-order across `doc` (optionally excluding imported files). */
  public static function allBlockIds(doc:Document, includeImported:Bool = true):Array<String> {
    final mainFile = doc.files.length > 0 ? doc.files[0] : null;
    final ids:Array<String> = [];
    final seen:Map<String, Bool> = [];
    function walk(blocks:Array<Block>):Void {
      for (block in blocks) {
        if (includeImported || mainFile == null || block.file == mainFile) {
          final id = block.id;
          if (id != null && id != "" && !seen.exists(id)) {
            seen.set(id, true);
            ids.push(id);
          }
        }
        walk(block.children);
      }
    }
    walk(doc.roots);
    return ids;
  }

  /** Focus `loc` inside `codeState` against `source` (preserves unsaved drafts and formats imported notices). */
  public static function focusLocation(codeState:HxonCodeState, source:String, loc:HxonSourceLocation,
      ?importedNotice:String):Bool {
    final notice = loc.imported
      ? (importedNotice != null && importedNotice != "" ? importedNotice
      : '#${loc.blockId} (${loc.kind}) is defined in imported file ${loc.fileName()}:${loc.line}:${loc.column}')
      : "";
    return codeState.focusLineInSource(source, loc.line, loc.blockId, loc.file, loc.imported, loc.column, notice);
  }

  static function firstNonSpaceByteAtLine(text:String, line:Int):Null<Int> {
    if (line < 1) return null;
    final bytes = Bytes.ofString(text);
    final len = bytes.length;
    var current = 1;
    var i = 0;
    while (current < line) {
      if (i >= len) return null;
      final c = bytes.get(i++);
      if (c == 13) {
        if (i < len && bytes.get(i) == 10) i++;
        current++;
      } else if (c == 10) {
        current++;
      }
    }
    while (i < len) {
      final c = bytes.get(i);
      if (c == 32 || c == 9) i++;
      else break;
    }
    return i;
  }
}
