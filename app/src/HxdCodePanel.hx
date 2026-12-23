package app;

import app.HxdCodeIndex.HxdCodeBlock;
import haxeon.canvas.FontCollection.FontFamily;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextDecoration;
import haxeon.ui.widgets.text.TextField;
import haxeon.ui.widgets.text.TextEditorState.TextSelection;
import std.Observable;

class HxdCodeState implements Observable {
  @:unobservable var cached:Null<HxdCodeIndex>;
  public var hover:String = "";
  public var jump:Null<String>;
  public var jumpSelection:String = "";
  @:unobservable var lastSelection:Null<String>;
  @:unobservable var revealOffset:Null<Int>;
  public var localRoom:String = "";

  public function new() {}

  public function reveal(selection:String, offset:Null<Int>):Null<Int> {
    if (selection != lastSelection) {
      lastSelection = selection;
      revealOffset = offset;
    }
    return revealOffset;
  }

  public function index(source:String):HxdCodeIndex {
    final current = cached;
    if (current != null && current.source == source) return current;
    final next = new HxdCodeIndex(source);
    cached = next;
    return next;
  }
}

class HxdCodePanel implements View {
  final session:ProjectDocumentSession;
  final state:ArchitectureSession;

  /** Register the source font explicitly, so the platform's fallback cannot substitute a proportional face. */
  public static function loadFont(fonts:haxeon.ui.FontCollection):Void
    fonts.addData("Liberation Mono",
      std.encoding.Base64.decode(Embed.text("../assets/fonts/LiberationMono-Regular.ttf.base64")).unwrap(),
      FontFamily.Monospace);

  public function new(session:ProjectDocumentSession, state:ArchitectureSession) {
    this.session = session;
    this.state = state;
  }

  function selectedSource(index:HxdCodeIndex):Null<HxdCodeBlock> {
    final selected = session.scene.selectedId;
    if (selected == "scene") return index.definition(state.code.localRoom);
    if (!selected.startsWith("hxd:")) return null;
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

  function selectBlock(block:Null<HxdCodeBlock>):Void {
    while (block != null) {
      final token = block.id;
      if (token != null) {
        final id = token.text.substr(1);
        final key = "hxd:" + id;
        if (session.scene.object(key) != null) {
          state.code.localRoom = "";
          final selected = session.scene.selectedId;
          if (!selected.startsWith("hxd:") || ArchitectureGeometry.sourceId(selected) != id) session.scene.select(key);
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
            session.scene.select("hxd:" + panel.id);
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
    final selection = targetId == null ? null : new TextSelection(targetId.start, targetId.end, 0, 0);
    final activeLine = selected == null ? [] : [
      new TextDecoration(selected.header.start, selected.header.start,
        Color.rgba(tokens.accent.red, tokens.accent.green, tokens.accent.blue, 0.13), WholeLineBackground)
    ];

    final toolbar = new LayoutStyle {
      width = LayoutAxis.grow(),
      padding = new Insets(8, 4, 8, 4),
      childGap = 6,
      childAlignY = LayoutAlignmentY.Center,
      background = tokens.surfaceRaised
    };
    final button = new LayoutStyle {height = LayoutAxis.fixed(25), padding = new Insets(9, 0, 9, 0)};
    final dirty = state.draft != state.accepted;
    final status = state.pending ? "Checking changes…" : dirty ? "Draft has errors" : "In sync";
    final hover = code.hover;
    final rows = [new Keyed("toolbar",
      new Row([new Keyed("status", new MiddleEllipsisText(hover == "" ? status : hover, false)),
      new Keyed("revert", new Button("Revert", button, () -> {
        code.jump = null;
        code.hover = "";
        state.input(state.accepted);
      }, enabled: dirty)),
        new Keyed("apply", new Button("Apply", button, () -> state.submit(), enabled: dirty))], toolbar))];
    final message = state.message;
    if (message != "") rows.push(new Keyed("message", new Text(message,
      new LayoutStyle {width = LayoutAxis.grow(), padding = new Insets(8, 3, 8, 5)}, null,
      TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    function selectCaret(selection:TextSelection):Void {
      code.jump = null;
      final draft = code.index(state.draft);
      selectBlock(draft.blockAt(selection.focus));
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
      code.jumpSelection = selectedKey();
      code.jump = id;
      code.reveal(code.jumpSelection, null);
      return true;
    }

    function showHover(position:Int, _:UiEvent):Void {
      final token = index.tokenAt(position);
      final id = token?.target;
      var hint = "";
      if (id != null) {
        final definition = index.definition(id);
        hint = definition == null
          ? 'Unresolved reference #${id}' : definition.description() + "  ·  Ctrl-click to jump";
      } else if (token?.kind == Id) hint = index.blockAt(position)?.description() ?? "";
      if (code.hover != hint) code.hover = hint;
    }

    final sourceEvents = new RootModifier().on(HoverLeave, _ -> code.hover = "");
    rows.push(new Keyed("source", sourceEvents.modify(new TextField(source, text -> {
      code.jump = null;
      code.hover = "";
      state.input(text);
    }, new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      padding = new Insets(0, 4, 4, 0),
      background = tokens.surfaceSunken
    }, "HXD source", new TextStyle(13, FontFamily.Monospace), multiline: true, classes: [EditorStyles.HxdSource],
      tabWidth: 2,
      wrap: TextWrap.None, codeWordBoundaries: true,
      onSelectionChange: selectCaret,
      onTextPointerDown: pressReference,
      onTextPointerMove: showHover,
      selectionProvider: () -> selection,
      paintRunProvider: (start, end) -> index.colors(start, end, tokens.textPrimary, tokens.textSecondary,
      tokens.accent),
      decorationProvider: (start, end) -> selected != null && selected.header.start >= start
      && selected.header.start < end
      ? activeLine : [],
      lineNumbers: true, revealOffset: targetId?.start ?? reveal))));
    final layout = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return new Column(rows, layout).build(context);
  }

  function selectedKey():String
    return session.scene.selectedId == "scene" ? "room:" + state.code.localRoom : session.scene.selectedId;
}
