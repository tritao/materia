package bimkit.ui;

import std.schema.HxonCodeHints;
import std.schema.HxonCodeHints.HxonBoundDocument;
import std.schema.HxonCodeIndex;
import std.schema.HxonCodeIndex.HxonSourceBlock;
import app.core.project.DocumentSessionSurface;
import app.core.ui.EditorStyles;
import archkit.Plan;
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
import haxeon.ui.hxon.HxonCodeColors;
import std.schema.Schema;

struct HxonCodePanel implements View {
  @:processWide("immutable compiled schema constant, never mutated")
  static final BUILDING_SCHEMA = switch Plan.schema() {
    case Ok(value): value;
    case Err(error): throw Exception('Invalid building schema: $error');
  };

  /** Cached building HXON schema used by `ArchitectureSession`. */
  public static function buildingSchema():Schema return BUILDING_SCHEMA;

  /** Bind a loaded building `Plan` to `HxonCodeHints` for formula hover evaluation. */
  public static function bindPlan(plan:Plan):HxonBoundDocument return HxonCodeHints.bind(plan.binding);

  public function new(final session:DocumentSessionSurface, final state:ArchitectureSession) {}

  function selectedSource(index:HxonCodeIndex):Null<HxonSourceBlock> {
    final selected = session.sceneSurface.selectedId;
    if (selected == "scene") return index.definition(state.localRoom);
    final resolved = state.resolveSceneRecordId(selected);
    if (resolved != null) {
      final found = index.definition(resolved);
      if (found != null) return found;
    }
    if (!selected.startsWith("hxon:")) return null;
    return index.definition(ArchitectureGeometry.sourceId(selected));
  }

  /**
   * The ID in the `target` of the `lock` at codepoint `offset`, or null elsewhere. The schema has it as text, not as a
   * reference, since it can also name a wall that the building derives from its rooms.
   */
  public static function lockTarget(index:HxonCodeIndex, offset:Int):Null<String> {
    final token = index.tokenAt(offset);
    final block = index.blockAt(offset);
    if (token == null || token.kind != StringValue || block == null || block.header.text != "lock") return null;
    final before = index.tokensIn(block.open, token.start).filter(other -> other.kind != Comment);
    final count = before.length;
    return count > 1 && before[count - 1].text == "=" && before[count - 2].text == "target"
      ? token.text.removePrefix("\"").removeSuffix("\"") : null;
  }

  function selectBlock(block:Null<HxonSourceBlock>):Void {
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
    final selection = shownProblem
      ?? (if (focusRange != null) focusRange else if (targetId != null) TextSelection(targetId.start, targetId.end, 0,
      0) else if (inserted == null) null else TextSelection(inserted, inserted, 0, 0));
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
    final hints = code.hintsFor(source, !dirty ? bindPlan(state.plan) : null, session.variant);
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
      final id = index.tokenAt(position)?.target ?? lockTarget(index, position);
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
      // A lock's target says what the block it names says.
      final locked = lockTarget(index, position);
      final named = locked == null ? null : index.definition(locked)?.id;
      final next = hints.hover(named?.start ?? position);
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
      paintRunProvider: (start, end) -> HxonCodeColors.runs(index, start, end, tokens.textPrimary, tokens.textSecondary,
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
    return session.sceneSurface.selectedId == "scene"
      ? "room:" + state.localRoom : session.sceneSurface.selectedId;
}
