package app.cad;

import app.bim.ArchitectureGeometry;
import app.bim.ArchitectureSession;
import app.cad.HxonCodeHints.HxonCompletion;
import app.cad.HxonCodeHints.HxonHint;
import app.cad.HxonCodeHints.HxonSuggestion;
import app.cad.HxonCodeIndex.HxonCodeBlock;
import app.project.ProjectDocumentSession;
import app.ui.EditorStyles;
import archkit.BuildingInput;
import haxeon.canvas.FontCollection.FontFamily;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiEventPhase;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextDecoration;
import haxeon.ui.widgets.text.TextEditorState.TextSelection;
import haxeon.ui.widgets.text.TextField;
import materia.project.Patterns;
import std.Observable;
import std.document.DocumentVariant;
import std.document.ImportResolver;
import std.schema.Binding;
import std.schema.HxonAssist;
import std.schema.HxonAssist.HxonDefinition;
import std.schema.Schema;

class HxonCodeState implements Observable {
  static final POSITION = Patterns.compile("\\(byte ([0-9]+)\\)");
  static final BLOCK_ID = Patterns.compile("#([A-Za-z0-9][A-Za-z0-9_-]*)");

  static final defaultSchema = switch archkit.Plan.schema() {
    case Ok(value): value;
    case Err(error): throw Exception('Invalid building schema: $error');
  };

  /** Active HXON schema driving `std.schema.HxonAssist` intelligence (defaults to Building). */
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
    this.activeSchema = schema ?? defaultSchema;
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
      focusNotice = notice != null && notice != "" ? notice
        : '$tag is defined in imported file ${name == "" ? file : name}:$line:${focusColumn}';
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
    }
    else {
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
  public function hoverAt(source:String, offset:Int, ?binding:Binding<BuildingInput>,
      ?variant:DocumentVariant):Null<HxonHint>
    return hintsFor(source, binding, variant).hover(offset);

  /** Go-to-definition target at codepoint `offset` (`import`, `#id`, or `#id.field`) via `std.schema.HxonAssist`. */
  public function definitionAt(source:String, offset:Int):Null<HxonDefinition>
    return HxonAssist.definition(source, HxonCodeIndex.toByteOffset(source, offset), importResolver, sourcePath);

  /** Schema-aware hints adapter for any HXON `source` under `activeSchema` and `importResolver`. */
  public function hintsFor(source:String, ?binding:Binding<BuildingInput>,
      ?variant:DocumentVariant):HxonCodeHints
    return HxonCodeHints(index(source), activeSchema, binding, variant, importResolver, sourcePath);

  /** What the active schema says about `source`, which is the text of `plan` when `applied`. */
  public function hints(source:String, plan:archkit.Plan, applied:Bool, ?variant:DocumentVariant):HxonCodeHints
    return hintsFor(source, applied ? plan.binding : null, variant);

  public function index(source:String):HxonCodeIndex {
    final current = cached;
    if (current != null && current.source == source && current.schema == activeSchema) return current;
    final next = HxonCodeIndex(source, activeSchema);
    cached = next;
    return next;
  }
}

struct HxonCodePanel implements View {

  /** Register the source font explicitly, so the platform's fallback cannot substitute a proportional face. */
  public static function loadFont(fonts:haxeon.ui.FontCollection):Void
    switch std.encoding.Base64.decode(Embed.text("../../assets/fonts/LiberationMono-Regular.ttf.base64")) {
      case Ok(data): fonts.addData("Liberation Mono", data, FontFamily.Monospace);
      case Err(error): throw Exception('The embedded source font is not Base64: $error');
    }

  public function new(final session:ProjectDocumentSession, final state:ArchitectureSession) {}

  function selectedSource(index:HxonCodeIndex):Null<HxonCodeBlock> {
    final selected = session.scene.selectedId;
    if (selected == "scene") return index.definition(state.code.localRoom);
    final resolved = state.resolveSceneRecordId(selected);
    if (resolved != null) {
      final found = index.definition(resolved);
      if (found != null) return found;
    }
    if (!selected.startsWith("hxon:")) return null;
    return index.definition(ArchitectureGeometry.sourceId(selected));
  }

  function selectBlock(block:Null<HxonCodeBlock>):Void {
    while (block != null) {
      final token = block.id;
      if (token != null) {
        final id = token.text.removePrefix("#");
        if (state.selectElementForBlock(id)) return;
      }
      block = block.parent;
    }
  }

  public function build(context:BuildContext):ViewRoot {
    final tokens = context.theme.tokens;
    final source = state.draft;
    final code = state.code;
    final index = code.index(source);
    final selectionKey = selectedKey();
    final jump = code.jumpSelection == selectionKey ? code.jump : null;
    final target = jump == null ? null : index.definition(jump);
    final targetId = target?.id;
    final selected = selectedSource(index);
    final selectedOffset = selected?.header?.start;
    final reveal = code.reveal(selectionKey, selectedOffset);
    final problem = state.draftError;
    final problemLine = problem == "" ? null : code.problemLine(source, problem);
    final shownProblem = code.showProblem ? problemLine : null;
    final inserted = code.inserted;
    final focusRange = code.focusImported ? null : code.focusRange;
    final selection = shownProblem ?? (focusRange != null ? focusRange
      : targetId != null ? TextSelection(targetId.start, targetId.end, 0, 0)
      : inserted == null ? null : TextSelection(inserted, inserted, 0, 0));
    final revealOffset:Null<Int> = if (shownProblem != null)
      (shownProblem.anchor + code.problemReveal).min(shownProblem.focus)
      else if (focusRange != null)(focusRange.anchor + code.focusReveal).min(focusRange.focus)
      else targetId?.start ?? reveal;
    final marks:Array<TextDecoration> = [];
    function markLine(offset:Int, color:Color, alpha:Float):Void
      marks.push(TextDecoration(offset, offset, Color.rgba(color.red, color.green, color.blue, alpha),
        WholeLineBackground));
    if (focusRange != null) markLine(focusRange.anchor, tokens.accent, 0.22);
    else if (selected != null) markLine(selected.header.start, tokens.accent, 0.13);
    if (problemLine != null) markLine(problemLine.anchor, tokens.danger, 0.2);

    final toolbar = LayoutStyle {
      width = LayoutAxis.grow(),
      padding = Insets(8, 4, 8, 4),
      childGap = 6,
      rowGap = 4,
      wrapMode = LayoutWrapMode.Wrap,
      childAlignY = LayoutAlignmentY.Center,
      background = tokens.surfaceRaised
    };
    final button = LayoutStyle {height = LayoutAxis.fixed(25), padding = Insets(9, 0, 9, 0)};
    final dirty = state.draft != state.accepted;
    final hints = code.hints(source, state.plan, !dirty, session.variant);
    final status = if (state.pending) "Checking changes…";
    else if (!dirty) "In sync";
    else if (problem != "") "Draft has errors";
    else if (state.restoredDraft) "Restored, not applied";
    else "Not applied";
    function hint(anchor:View, text:String):View
      return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);
    final rows = [Keyed("toolbar",
      Row([Keyed("status", SizedBox(MiddleEllipsisText(status, false,
      problem == "" ? null : TextStyleOverride.foreground(tokens.danger)),
      LayoutAxis.grow(48.0, 0.0, 1.0, 0.0), LayoutAxis.fit())),
      Keyed("format", hint(Button("Format", button, () -> {
        code.clearJump();
        code.hover = null;
        state.formatDraft();
      }), "Lay out this text the standard way. Its meaning and comments stay the same")),
        Keyed("revert", hint(Button("Revert", button, () -> {
      code.clearJump();
      code.hover = null;
      state.input(state.accepted);
    }, enabled: dirty), "Go back to the text that is applied to the building")),
      Keyed("apply", hint(Button("Apply", button, () -> state.submit(), enabled: dirty),
      "Apply this text to the building (Ctrl+Enter)"))], toolbar))];

    function messageText(text:String, color:Color, ?style:LayoutStyle):Text
      return Text(text, style ?? LayoutStyle {width = LayoutAxis.grow(), padding = Insets(8, 3, 8, 5)},
        color, TextStyleOverride.paragraph(TextWrap.WordCharacter));
    var field:Null<NodeId> = null;
    if (problem != "") {
      final message = state.message;
      rows.push(Keyed("problem",
        problemLine == null ? messageText(message, tokens.danger) : hint(Button(message,
        LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit(), padding = Insets(8, 3, 8, 5)},
        () -> {
          code.jumpToProblem();
          final id = field;
          if (id != null) _ = context.requestFocus(id);
        }, variant: ButtonVariant.Navigation,
          labelView: messageText(message, tokens.danger, LayoutStyle {width = LayoutAxis.grow()})),
          "Show the line with the error")));
    } else if (state.restoredDraft) {
      rows.push(Keyed("restored",
        messageText("Undo or Redo brought this text back. Choose Apply to use it, or Revert to drop it.",
        tokens.textSecondary)));
    }
    if (code.focusNotice != "") rows.push(Keyed("focus-notice", messageText(code.focusNotice, tokens.accent)));
    if (state.status != "") rows.push(Keyed("message", messageText(state.status, tokens.textPrimary)));

    function selectCaret(caret:TextSelection):Void {
      code.clearJump();
      code.caret = caret.focus;
      final draft = code.index(state.draft);
      selectBlock(draft.blockAt(caret.focus));
      code.reveal(selectedKey(), null);
    }

    function pressReference(position:Int, event:UiEvent):Bool {
      if (event.button != 0) return false;
      if (!(event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super))) {
        selectBlock(index.blockAt(position));
        code.reveal(selectedKey(), null);
        return false;
      }
      final def = code.definitionAt(source, position);
      if (def != null) {
        if (def.imported) {
          final blockId = def.blockId;
          if (blockId != null && state.focusBlock(blockId, false)) return true;
          final notice = blockId == null ? 'Imported file ${def.file}' : null;
          return code.focusLineInSource(source, def.line, blockId, def.file, true, def.column, notice);
        }
        final blockId = def.blockId;
        final defTarget = blockId == null ? null : index.definition(blockId);
        if (blockId != null && defTarget != null && defTarget.id != null
          && defTarget.id.start == HxonCodeIndex.toCodepointOffset(source, def.start)) {
          selectBlock(defTarget);
          code.clearJump();
          code.jumpSelection = selectedKey();
          code.jump = blockId;
          code.reveal(code.jumpSelection, null);
          return true;
        }
        if (defTarget != null) selectBlock(defTarget);
        return code.focusLineInSource(source, def.line, null, def.file, false, def.column);
      }
      final id = index.tokenAt(position)?.target;
      if (id == null) return false;
      final definition = index.definition(id);
      if (definition == null) return state.focusBlock(id, false);
      selectBlock(definition);
      code.clearJump();
      code.jumpSelection = selectedKey();
      code.jump = id;
      code.reveal(code.jumpSelection, null);
      return true;
    }

    function showHover(position:Int, _:UiEvent):Void {
      final next = hints.hover(position);
      if (code.hover != next) code.hover = next;
    }

    final sourceEvents = RootModifier().on(HoverLeave, _ -> code.hover = null).onRoot(root -> field = root.id);
    rows.push(Keyed("source", sourceEvents.modify(TextField(source, text -> {
      code.clearJump();
      code.hover = null;
      state.input(text);
    }, LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      padding = Insets(0, 4, 4, 0),
      background = tokens.surfaceSunken
    }, "HXON source", TextStyle(13, FontFamily.Monospace), multiline: true, classes: [EditorStyles.HxonSource],
      tabWidth: 2,
      wrap: TextWrap.None, codeWordBoundaries: true,
      onSelectionChange: selectCaret,
      onTextPointerDown: pressReference,
      onTextPointerMove: showHover,
      selectionProvider: () -> selection,
      paintRunProvider: (start, end) -> index.colors(start, end, tokens.textPrimary, tokens.textSecondary,
      tokens.accent),
      decorationProvider: (_, _) -> marks,
      lineNumbers: true, revealOffset:))));
    rows.push(Keyed("hints", footer(context, hints, () -> {
      final id = field;
      if (id != null) _ = context.requestFocus(id);
    })));
    final layout = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return applyKeys().modify(Column(rows, layout)).build(context);
  }

  /** Always two lines, so that neither pointing at the text nor writing it moves the text. */
  function footer(context:BuildContext, hints:HxonCodeHints, escaping focus:() -> Void):View {
    final tokens = context.theme.tokens;
    final code = state.code;
    final hover = code.hover;
    final caret = code.caret;
    final completion = hover != null || caret == null ? null : hints.complete(caret);
    final title = hover?.title ?? completion?.title ?? "Ctrl-click a reference to jump to it";
    function line(text:String):View return MiddleEllipsisText(text, false,
      TextStyleOverride.foreground(tokens.textSecondary));
    var second:View = line(hover?.detail ?? "");
    if (completion != null) {
      final button = LayoutStyle {height = LayoutAxis.fixed(20), padding = Insets(6, 0, 6, 0)};
      final choices = [for (item in completion.items) Keyed(item.text, Button(item.label, button, () -> {
        state.input(code.insert(state.draft, completion, item));
        focus();
      }))];
      second = ScrollView(Row(choices, LayoutStyle {width = LayoutAxis.fit(), childGap = 4}),
        LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fixed(22)}, ScrollAxis.Horizontal,
        showScrollbar: false, label: "Suggestions");
    }
    return Column([Keyed("title", line(title)), Keyed("detail", second)], LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(48),
      padding = Insets(8, 2, 8, 2),
      childGap = 2,
      background = tokens.surfaceRaised
    });
  }

  /** Ctrl+Enter applies the text. It is caught before the text field, which would insert a line break. */
  function applyKeys():RootModifier {
    function route(event:UiEvent):Void {
      if (event.key != UiKey.Enter
        || !(event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super))) {
        return;
      }
      if (event.kind == UiEventKind.KeyDown) state.submit();
      event.preventDefault();
      event.stopPropagation();
    }
    return RootModifier()
      .on(UiEventKind.KeyDown, route, UiEventPhase.Capture)
      .on(UiEventKind.KeyRepeat, route, UiEventPhase.Capture);
  }

  function selectedKey():String
    return session.scene.selectedId == "scene" ? "room:" + state.code.localRoom : session.scene.selectedId;
}
