package app;

import app.HxonCodeIndex.HxonCodeBlock;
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
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextDecoration;
import haxeon.ui.widgets.text.TextEditorState.TextSelection;
import haxeon.ui.widgets.text.TextField;
import materia.project.Patterns;
import std.Observable;

class HxonCodeState implements Observable {
  static final POSITION = Patterns.compile("\\(byte ([0-9]+)\\)");
  static final BLOCK_ID = Patterns.compile("#([A-Za-z0-9][A-Za-z0-9_-]*)");

  @:unobservable var cached:Null<HxonCodeIndex>;
  public var hover:String = "";
  public var jump:Null<String>;
  public var jumpSelection:String = "";
  /** Whether the text field selects the line of the draft's error, until the user moves the caret or edits. */
  public private(set) var showProblem:Bool = false;
  /** Moves by one codepoint with every request, since the field scrolls only to an offset that changed. */
  public private(set) var problemReveal:Int = 0;
  @:unobservable var lastSelection:Null<String>;
  @:unobservable var revealOffset:Null<Int>;
  public var localRoom:String = "";

  public function new() {}

  public function clearJump():Void {
    jump = null;
    showProblem = false;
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
    if (position != null) at = codepointOffset(source, Int.parse(position.group(1) ?? "").unwrapOr(0));
    else {
      final id = BLOCK_ID.find(problem)?.group(1);
      final block = id == null ? null : index(source).definition(id);
      if (block == null) return null;
      at = block.header.start;
    }
    var start = 0;
    for (line in source.split("\n")) {
      final end = start + line.codePointCount();
      if (at <= end) return new TextSelection(start, line.endsWith("\r") ? end - 1 : end, 0, 0);
      start = end + 1;
    }
    return null;
  }

  /** Errors count bytes, and the text field counts codepoints. */
  static function codepointOffset(source:String, byteOffset:Int):Int {
    final bytes = std.bytes.Bytes.ofString(source);
    var count = 0;
    for (i in 0...byteOffset.min(bytes.length)) if ((bytes.get(i) & 192) != 128) count++;
    return count;
  }

  public function index(source:String):HxonCodeIndex {
    final current = cached;
    if (current != null && current.source == source) return current;
    final next = new HxonCodeIndex(source);
    cached = next;
    return next;
  }
}

class HxonCodePanel implements View {
  final session:ProjectDocumentSession;
  final state:ArchitectureSession;

  /** Register the source font explicitly, so the platform's fallback cannot substitute a proportional face. */
  public static function loadFont(fonts:haxeon.ui.FontCollection):Void
    switch std.encoding.Base64.decode(Embed.text("../assets/fonts/LiberationMono-Regular.ttf.base64")) {
      case Ok(data): fonts.addData("Liberation Mono", data, FontFamily.Monospace);
      case Err(error): throw new Exception('The embedded source font is not Base64: $error');
    }

  public function new(session:ProjectDocumentSession, state:ArchitectureSession) {
    this.session = session;
    this.state = state;
  }

  function selectedSource(index:HxonCodeIndex):Null<HxonCodeBlock> {
    final selected = session.scene.selectedId;
    if (selected == "scene") return index.definition(state.code.localRoom);
    if (!selected.startsWith("hxon:")) return null;
    final id = ArchitectureGeometry.sourceId(selected);
    final direct = index.definition(id);
    if (direct != null) return direct;
    for (level in state.plan.levels) {
      for (panel in level.slabs) if (panel.id == id)
        return index.definition(panel.part.id) ?? index.definition(panel.space.id);
      for (wall in level.walls) if (wall.id == id) return index.definition(wall.owner);
    }
    return null;
  }

  function selectBlock(block:Null<HxonCodeBlock>):Void {
    while (block != null) {
      final token = block.id;
      if (token != null) {
        final id = token.text.substr(1);
        final key = "hxon:" + id;
        if (session.scene.object(key) != null) {
          state.code.localRoom = "";
          final selected = session.scene.selectedId;
          if (!selected.startsWith("hxon:") || ArchitectureGeometry.sourceId(selected) != id) session.scene.select(key);
          return;
        }
        for (i in 0...state.plan.levels.length) {
          final level = state.plan.levels[i];
          if (block.header.text == "level" && level.id == id) {
            state.showFloor(i);
            state.code.localRoom = "";
            session.scene.select("scene");
            return;
          }
          final panel = level.slabs.find(p -> p.part.id == id || p.space.id == id);
          if (panel != null) {
            state.code.localRoom = "";
            session.scene.select("hxon:" + panel.id);
            return;
          }
          if (level.spaces.exists(space -> space.id == id)) {
            state.showFloor(i);
            state.code.localRoom = id;
            session.scene.select("scene");
            return;
          }
        }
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
    final selectedOffset = selected == null ? null : selected.header.start;
    final reveal = code.reveal(selectionKey, selectedOffset);
    final problem = state.draftError;
    final problemLine = problem == "" ? null : code.problemLine(source, problem);
    final shownProblem = code.showProblem ? problemLine : null;
    final selection = shownProblem ?? (targetId == null ? null : new TextSelection(targetId.start, targetId.end, 0, 0));
    final revealOffset = shownProblem == null
      ? targetId?.start ?? reveal : (shownProblem.anchor + code.problemReveal).min(shownProblem.focus);
    final marks:Array<TextDecoration> = [];
    function markLine(offset:Int, color:Color, alpha:Float):Void
      marks.push(new TextDecoration(offset, offset, Color.rgba(color.red, color.green, color.blue, alpha),
        WholeLineBackground));
    if (selected != null) markLine(selected.header.start, tokens.accent, 0.13);
    if (problemLine != null) markLine(problemLine.anchor, tokens.danger, 0.2);

    final toolbar = new LayoutStyle {
      width = LayoutAxis.grow(),
      padding = new Insets(8, 4, 8, 4),
      childGap = 6,
      rowGap = 4,
      wrapMode = LayoutWrapMode.Wrap,
      childAlignY = LayoutAlignmentY.Center,
      background = tokens.surfaceRaised
    };
    final button = new LayoutStyle {height = LayoutAxis.fixed(25), padding = new Insets(9, 0, 9, 0)};
    final dirty = state.draft != state.accepted;
    final status = if (state.pending) "Checking changes…";
    else if (!dirty) "In sync";
    else if (problem != "") "Draft has errors";
    else if (state.restoredDraft) "Restored, not applied";
    else "Not applied";
    function hint(anchor:View, text:String):View
      return new Tooltip(anchor, new Text(text), placement: TooltipPlacement.Below);
    final rows = [new Keyed("toolbar",
      new Row([new Keyed("status", new SizedBox(new MiddleEllipsisText(status, false,
      problem == "" ? null : TextStyleOverride.foreground(tokens.danger)),
      LayoutAxis.grow(48.0, 0.0, 1.0, 0.0), LayoutAxis.fit())),
      new Keyed("format", hint(new Button("Format", button, () -> {
        code.clearJump();
        code.hover = "";
        state.formatDraft();
      }), "Lay out this text the standard way. Its meaning and comments stay the same")),
        new Keyed("revert", hint(new Button("Revert", button, () -> {
      code.clearJump();
      code.hover = "";
      state.input(state.accepted);
    }, enabled: dirty), "Go back to the text that is applied to the building")),
      new Keyed("apply", hint(new Button("Apply", button, () -> state.submit(), enabled: dirty),
      "Apply this text to the building (Ctrl+Enter)"))], toolbar))];

    function messageText(text:String, color:Color, ?style:LayoutStyle):Text
      return new Text(text, style ?? new LayoutStyle {width = LayoutAxis.grow(), padding = new Insets(8, 3, 8, 5)},
        color, TextStyleOverride.paragraph(TextWrap.WordCharacter));
    var field:Null<NodeId> = null;
    if (problem != "") {
      final message = state.message;
      rows.push(new Keyed("problem",
        problemLine == null ? messageText(message, tokens.danger) : hint(new Button(message,
        new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.fit(), padding = new Insets(8, 3, 8, 5)},
        () -> {
          code.jumpToProblem();
          final id = field;
          if (id != null) _ = context.requestFocus(id);
        }, variant: ButtonVariant.Navigation,
          labelView: messageText(message, tokens.danger, new LayoutStyle {width = LayoutAxis.grow()})),
          "Show the line with the error")));
    } else if (state.restoredDraft) rows.push(new Keyed("restored",
      messageText("Undo or Redo brought this text back. Choose Apply to use it, or Revert to drop it.",
      tokens.textSecondary)));
    if (state.status != "") rows.push(new Keyed("message", messageText(state.status, tokens.textPrimary)));

    function selectCaret(caret:TextSelection):Void {
      code.clearJump();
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
      final id = index.tokenAt(position)?.target;
      if (id == null) return false;
      final definition = index.definition(id);
      if (definition == null) return false;
      selectBlock(definition);
      code.clearJump();
      code.jumpSelection = selectedKey();
      code.jump = id;
      code.reveal(code.jumpSelection, null);
      return true;
    }

    function showHover(position:Int, _:UiEvent):Void {
      final token = index.tokenAt(position);
      final id = token?.target;
      var hoverText = "";
      if (id != null) {
        final definition = index.definition(id);
        hoverText = definition == null
          ? 'Unresolved reference #${id}' : definition.description() + "  ·  Ctrl-click to jump";
      } else if (token?.kind == Id) hoverText = index.blockAt(position)?.description() ?? "";
      if (code.hover != hoverText) code.hover = hoverText;
    }

    final sourceEvents = new RootModifier().on(HoverLeave, _ -> code.hover = "").onRoot(root -> field = root.id);
    rows.push(new Keyed("source", sourceEvents.modify(new TextField(source, text -> {
      code.clearJump();
      code.hover = "";
      state.input(text);
    }, new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      padding = new Insets(0, 4, 4, 0),
      background = tokens.surfaceSunken
    }, "HXON source", new TextStyle(13, FontFamily.Monospace), multiline: true, classes: [EditorStyles.HxonSource],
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
    // Always there, so that pointing at a reference neither moves the text nor hides the status.
    rows.push(new Keyed("hover", new Row([new Keyed("text",
      new MiddleEllipsisText(code.hover == "" ? "Ctrl-click a reference to jump to it" : code.hover, false,
      TextStyleOverride.foreground(tokens.textSecondary)))],
      new LayoutStyle {
        width = LayoutAxis.grow(),
        height = LayoutAxis.fixed(24),
        padding = new Insets(8, 2, 8, 2),
        childAlignY = LayoutAlignmentY.Center,
        background = tokens.surfaceRaised
      })));
    final layout = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return applyKeys().modify(new Column(rows, layout)).build(context);
  }

  /** Ctrl+Enter applies the text. It is caught before the text field, which would insert a line break. */
  function applyKeys():RootModifier {
    function route(event:UiEvent):Void {
      if (event.key != UiKey.Enter
        || !(event.modifiers.contains(UiModifier.Control) || event.modifiers.contains(UiModifier.Super))) return;
      if (event.kind == UiEventKind.KeyDown) state.submit();
      event.preventDefault();
      event.stopPropagation();
    }
    return new RootModifier()
      .on(UiEventKind.KeyDown, route, UiEventPhase.Capture)
      .on(UiEventKind.KeyRepeat, route, UiEventPhase.Capture);
  }

  function selectedKey():String
    return session.scene.selectedId == "scene" ? "room:" + state.code.localRoom : session.scene.selectedId;
}
