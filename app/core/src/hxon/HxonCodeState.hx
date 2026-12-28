package app.core.hxon;

import app.core.hxon.HxonCodeHints.HxonBoundDocument;
import app.core.hxon.HxonCodeHints.HxonCompletion;
import app.core.hxon.HxonCodeHints.HxonHint;
import app.core.hxon.HxonCodeHints.HxonSuggestion;
import haxeon.ui.widgets.text.TextEditorState.TextSelection;
import materia.project.Patterns;
import std.Observable;
import std.document.DocumentVariant;
import std.document.ImportResolver;
import std.schema.HxonAssist;
import std.schema.HxonAssist.HxonDefinition;
import std.schema.Schema;

/** Domain-free editor state for HXON code views: active schema, hover/completion, diagnostics, and source-link focus. */
class HxonCodeState implements Observable {
  @:processWide("compiled read-only regex constant")
  static final POSITION = Patterns.compile("\\(byte ([0-9]+)\\)");
  @:processWide("compiled read-only regex constant")
  static final BLOCK_ID = Patterns.compile("#([A-Za-z0-9][A-Za-z0-9_-]*)");
  @:processWide("immutable compiled schema constant, never mutated")
  static final EMPTY_SCHEMA = switch Schema.fromFields("document", []) {
    case Ok(value): value;
    case Err(error): throw Exception('Invalid empty schema: $error');
  };

  /** Active HXON schema driving `std.schema.HxonAssist` intelligence. */
  @:unobservable public var activeSchema:Schema;
  /** Optional cross-file `import "..."` resolver for in-process `HxonAssist` completion, hover, and definition. */
  @:unobservable public var importResolver:Null<ImportResolver> = null;
  /** Optional logical/disk path of the edited document for resolving relative `import "..."` paths. */
  @:unobservable public var sourcePath:Null<String> = null;
  @:unobservable var cached:Null<HxonCodeIndex>;
  public var hover:Null<HxonHint>;
  /** The caret, while the text field reports one. */
  public var caret:Null<Int>;
  /** Where a chosen suggestion left the caret, until the user moves it or edits. */
  public private(set) var inserted:Null<Int>;
  public var jump:Null<String>;
  public var jumpSelection:String = "";
  /** Whether the text field selects the line of the draft's error, until the user moves the caret or edits. */
  public private(set) var showProblem:Bool = false;
  /** Moves by one codepoint with every request, since the field scrolls only to an offset that changed. */
  public private(set) var problemReveal:Int = 0;
  /** Programmatic source-link target (from 3D scene, Inspector, or Delivery diagnostics). */
  public private(set) var focusedBlockId:Null<String> = null;
  public private(set) var focusLine:Null<Int> = null;
  public private(set) var focusColumn:Int = 1;
  public private(set) var focusFile:String = "";
  public private(set) var focusImported:Bool = false;
  public private(set) var focusRange:Null<TextSelection> = null;
  public private(set) var focusNotice:String = "";
  /** Moves by one codepoint on repeated focus requests so TextField always scrolls to the target line. */
  public private(set) var focusReveal:Int = 0;
  @:unobservable var lastSelection:Null<String>;
  @:unobservable var revealOffset:Null<Int>;
  public var localRoom:String = "";

  public function new(?schema:Schema, ?importResolver:ImportResolver, ?sourcePath:String) {
    this.activeSchema = schema ?? EMPTY_SCHEMA;
    this.importResolver = importResolver;
    this.sourcePath = sourcePath;
  }

  /** Reconfigure the active schema, import resolver, and/or source path for `HxonAssist` intelligence. */
  public function configure(?schema:Schema, ?importResolver:ImportResolver, ?sourcePath:String):Void {
    if (schema != null) activeSchema = schema;
    this.importResolver = importResolver;
    this.sourcePath = sourcePath;
    cached = null;
  }

  public function clearFocus():Void {
    focusedBlockId = null;
    focusLine = null;
    focusColumn = 1;
    focusFile = "";
    focusImported = false;
    focusRange = null;
    focusNotice = "";
  }

  public function clearJump():Void {
    jump = null;
    inserted = null;
    showProblem = false;
    clearFocus();
  }

  static function fileNameOf(path:String):String {
    if (path == "") return "";
    final normalized = path.replace("\\", "/");
    return normalized.splitOnceLast("/")?.after ?? normalized;
  }

  /** Codepoint selection covering 1-based `line` in `source`, or null when out of range. */
  public static function lineSelection(source:String, line:Int):Null<TextSelection> {
    if (line < 1) return null;
    var current = 1;
    var start = 0;
    for (row in source.split("\n")) {
      final end = start + row.codePointCount();
      if (current == line) return TextSelection(start, row.endsWith("\r") ? end - 1 : end, 0, 0);
      start = end + 1;
      current++;
    }
    return null;
  }

  /** Codepoint start offset of 1-based `line` in `source`. */
  public static function offsetAtLine(source:String, line:Int):Int {
    if (line <= 1) return 0;
    var current = 1;
    var start = 0;
    for (row in source.split("\n")) {
      if (current == line) return start;
      start += row.codePointCount() + 1;
      current++;
    }
    return source.codePointCount();
  }

  /** Codepoint offset of the first non-space/tab character on 1-based `line`, or null if out of range. */
  public static function firstNonSpaceAtLine(source:String, line:Int):Null<Int> {
    if (line < 1) return null;
    var current = 1;
    var start = 0;
    for (row in source.split("\n")) {
      final len = row.codePointCount();
      if (current == line) {
        var indent = 0;
        var cursor = row.startIndex();
        final endIdx = row.endIndex();
        while (cursor.isBefore(endIdx)) {
          final next = row.indexAfter(cursor);
          final ch = row.slice(cursor, next);
          if (ch == " " || ch == "\t") indent++;
          else break;
          cursor = next;
        }
        final cleanLen = row.endsWith("\r") ? len - 1 : len;
        return start + indent.min(cleanLen);
      }
      start += len + 1;
      current++;
    }
    return null;
  }

  /** 1-based line number containing codepoint `offset` in `source`. */
  public static function lineAtOffset(source:String, offset:Int):Int {
    if (offset <= 0) return 1;
    var line = 1;
    var start = 0;
    for (row in source.split("\n")) {
      final end = start + row.codePointCount();
      if (offset <= end) return line;
      start = end + 1;
      line++;
    }
    return line > 1 ? line - 1 : 1;
  }

  /** Reverse lookup: block `#id` (without `#`) covering 1-based `line` in `source`, or null. */
  public function blockIdAtLine(source:String, line:Int):Null<String>
    return HxonSourceLinks.blockIdAtLineInText(source, line);

  /**
   * Programmatically focus and highlight a target line/block in `source` without modifying `source`.
   * When `imported` is true, records the imported kit location and notice without jumping to a wrong main-file line.
   */
  public function focusLineInSource(source:String, line:Int, ?blockId:String, file:String = "",
      imported:Bool = false, column:Int = 1, ?notice:String):Bool {
    jump = null;
    inserted = null;
    showProblem = false;
    focusedBlockId = blockId;
    focusFile = file;
    focusImported = imported;
    focusColumn = column < 1 ? 1 : column;
    if (imported) {
      focusLine = line;
      focusRange = null;
      final name = fileNameOf(file);
      final tag = blockId == null || blockId == "" ? "Block" : '#$blockId';
      final displayFile = name == "" ? file : name;
      focusNotice = if (notice != null && notice != "") notice
        else '$tag is defined in imported file $displayFile:$line:${focusColumn}';
      return true;
    }
    var targetLine = line;
    if (blockId != null && blockId != "") {
      final liveBlock = index(source).definition(blockId);
      if (liveBlock != null) {
        targetLine = lineAtOffset(source, liveBlock.header.start);
        final lineStart = offsetAtLine(source, targetLine);
        focusColumn = liveBlock.header.start - lineStart + 1;
      }
    }
    final range = lineSelection(source, targetLine);
    if (range == null) return false;
    focusLine = targetLine;
    focusRange = range;
    focusNotice = notice ?? "";
    focusReveal = 1 - focusReveal;
    return true;
  }

  /** The text with a suggestion in it. The caret goes after the suggestion. */
  public function insert(source:String, completion:HxonCompletion, choice:HxonSuggestion):String {
    clearJump();
    hover = null;
    final end = completion.start + choice.text.codePointCount();
    inserted = end;
    caret = end;
    return HxonCodeIndex.slice(source, 0, completion.start) + choice.text
      + HxonCodeIndex.slice(source, completion.end, source.codePointCount());
  }

  public function jumpToProblem():Void {
    jump = null;
    showProblem = true;
    problemReveal = 1 - problemReveal;
  }

  public function reveal(selection:String, offset:Null<Int>):Null<Int> {
    if (selection != lastSelection) {
      lastSelection = selection;
      revealOffset = offset;
    }
    return revealOffset;
  }

  /**
   * The line an error in `source` is on, as codepoint offsets: the position the error gives, or else the block whose ID
   * it names. Null when it gives neither.
   */
  public function problemLine(source:String, problem:String):Null<TextSelection> {
    final position = POSITION.find(problem);
    var at = 0;
    if (position != null) {
      at = HxonCodeIndex.toCodepointOffset(source, Int.parse(position.group(1) ?? "").unwrapOr(0));
    } else {
      final id = BLOCK_ID.find(problem)?.group(1);
      final block = id == null ? null : index(source).definition(id);
      if (block == null) return null;
      at = block.header.start;
    }
    var start = 0;
    for (line in source.split("\n")) {
      final end = start + line.codePointCount();
      if (at <= end) return TextSelection(start, line.endsWith("\r") ? end - 1 : end, 0, 0);
      start = end + 1;
    }
    return null;
  }

  /** Completion candidates at codepoint `offset` in `source` using `activeSchema` and `importResolver`. */
  public function complete(source:String, offset:Int):Null<HxonCompletion>
    return hintsFor(source).complete(offset);

  /** Hover hint at codepoint `offset` in `source` using `activeSchema` and `importResolver`. */
  public function hoverAt(source:String, offset:Int, ?binding:HxonBoundDocument,
      ?variant:DocumentVariant):Null<HxonHint>
    return hintsFor(source, binding, variant).hover(offset);

  /** Go-to-definition target at codepoint `offset` (`import`, `#id`, or `#id.field`) via `std.schema.HxonAssist`. */
  public function definitionAt(source:String, offset:Int):Null<HxonDefinition>
    return HxonAssist.definition(source, HxonCodeIndex.toByteOffset(source, offset), importResolver, sourcePath);

  /** Schema-aware hints adapter for any HXON `source` under `activeSchema` and `importResolver`. */
  public function hintsFor(source:String, ?binding:HxonBoundDocument, ?variant:DocumentVariant):HxonCodeHints
    return HxonCodeHints(index(source), activeSchema, binding, variant, importResolver, sourcePath);

  public function index(source:String):HxonCodeIndex {
    final current = cached;
    if (current != null && current.source == source && current.schema == activeSchema) return current;
    final next = HxonCodeIndex(source, activeSchema);
    cached = next;
    return next;
  }
}
