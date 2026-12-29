package tests;

import app.EditorApp;
import app.core.testing.UiQuery;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.semantics.Semantics.AccessibilityState;
import materia.bim.ui.ArchitectureSession;
import std.fs.Files;

class DesignHostTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  public static function run():Void {
    final directory = "build/design-host-tests";
    Files.createDirectory(directory).unwrap();
    final path = directory + "/building.hxon";
    final source = Embed.text("../../../../aec/arch/examples/house.hxon");
    Files.writeText(path, source).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = EditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final session = editor.session;
    final manifest = directory + "/materia.project.hxon";
    final generatorSource =
      'project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "Preview" function = "preview" } }';
    Files.writeText(manifest, generatorSource).unwrap();
    editor.documents.requestOpenPath(manifest);
    check(editor.documents.needsTrustConfirmation(), "Missing manifest confirmation");
    Files.writeText(manifest, generatorSource.replace("Preview", "Changed")).unwrap();
    editor.documents.resolveTrust(true);
    check(editor.documents.error?.contains("manifest changed") == true, "Changed manifest passed approval");
    editor.documents.dismissError();
    session.open(path);
    editor.documentChanged();
    final frame = LayoutFrame(1320, 900);
    editor.submit(frame);
    codeReferences();
    final editing = session.extensions.get(ArchitectureSession.DOC_KEY) ?? throw Exception("Missing building session");
    check(editor.workspace.isOpen("floor-plan"), "Missing plan panel");
    editor.workspace.activate("hxon-source");
    editor.submit(frame);
    final index = std.schema.HxonCodeIndex("// café\n" + source);
    final root = index.definition("1") ?? throw Exception("Missing indexed building");
    check(root.header.start == 8, "Navigation lost Unicode offsets");
    final before = editing.accepted;
    editing.input(before.replace("Riverside", "Hillside"));
    editing.submit();
    check(session.isDirty() && editing.accepted.contains("Hillside"), "Building edit failed");
    session.document.undo();
    check(editing.accepted == before, "Building undo failed");
    session.document.redo();
    session.save();
    final saved = Files.readText(path).unwrap();
    check(saved.contains("Hillside") && !session.isDirty(), "Building save failed");
    codePanel(editor, editing, frame);
    editing.input("Building {");
    var refused = false;
    try session.save() catch (_:Exception) refused = true;
    check(refused && Files.readText(path).unwrap() == saved, "Invalid draft overwrote the file");
    editor.openNewTab();
    editor.submit(frame);
    check(editor.session != session && editor.session.extensions.get(ArchitectureSession.DOC_KEY) == null,
      "New tab reused building");
    final reloaded = EditorApp(fonts, directory + "/reload.json");
    defer reloaded.dispose();
    reloaded.restoreLiveState(editor.liveState());
    check(reloaded.openTabs.length == 2 && reloaded.activeTabIndex == 1, "Reload lost inactive tabs");
    reloaded.switchTab(0);
    check(reloaded.session.extensions.get(ArchitectureSession.DOC_KEY)?.draft == "Building {"
      && reloaded.session.isDirty(), "Reload lost draft");
    editor.closeTab(0);
    check(editor.documents.blocked(), "Closing dirty tab bypassed confirmation");
    editor.documents.resolve("cancel");
    editor.submit(frame);
    check(editor.session == session && editing.draft == "Building {", "Cancel lost the draft");
    editor.closeTab(0);
    editor.documents.resolve("discard");
    check(editor.openTabs.length == 1 && editor.session != session, "Discard closed wrong tab");
  }

  /** The code index tells the ID a block has from a value that refers to one, wherever the value stands. */
  static function codeReferences():Void {
    final source = 'defaults wall { height = 3m }\n'
      + 'wall "North" #north-wall { assembly = #ext-153 color = "#41484D" }\n'
      + 'layer #ext-153 { }\n' + 'space { bounds = [#north-wall, #East_2] }';
    final index = std.schema.HxonCodeIndex(source);
    function token(text:String, ?after:String) {
      final start = after == null || after == "" ? source.startIndex() : (source.find(after) ?? source.startIndex());
      final found = source.find(text, start);
      return found == null ? null : index.tokenAt(source.slice(source.startIndex(), found).byteLength() + 1);
    }
    final own = token("#north-wall");
    check(own != null && own.kind == Id && own.target == null && own.text == "#north-wall",
      "A block's own ID is a reference");
    final assembly = token("#ext-153");
    check(assembly?.kind == Reference && assembly?.target == "ext-153", "A field's #id is no reference");
    check(index.definition("ext-153")?.header?.text == "layer", "The reference has no definition");
    final listed = token("#north-wall", "bounds");
    check(listed?.kind == Reference && listed?.target == "north-wall", "An #id in a list is no reference");
    check(index.definition("north-wall")?.label == "North", "A readable ID has no definition");
    final missing = token("#East_2");
    check(missing?.target == "East_2" && index.definition("East_2") == null, "An unknown #id has no target");
    check(token("#41484D")?.kind == StringValue, "A color is a reference");
    check(index.tokenAt(0)?.kind == Declaration, "defaults is not a keyword");
  }

  /** What the Code panel says about valid, restored and wrong text, and how the keyboard and the error lead on. */
  static function codePanel(editor:EditorApp, editing:materia.bim.ui.ArchitectureSession, frame:LayoutFrame):Void {
    final accepted = editing.accepted;
    function settle():haxeon.ui.core.RenderNode {
      std.time.Clock.sleep(0.45);
      editing.tick();
      editor.submit(frame);
      return editor.submit(frame);
    }
    function shows(label:String):Bool return UiQuery.find(editor.submit(frame), label) != null;

    editing.input(accepted.replace("Hillside", "Lakeside"));
    check(shows("Checking changes…"), "Unchecked text has no status");
    editor.session.document.undo();
    editor.session.document.redo();
    _ = settle();
    check(editing.draft != editing.accepted && editing.restoredDraft && editing.draftError == "",
      "Valid restored text is an error");
    check(shows("Restored, not applied") && !shows("Draft has errors"), "Restored text has the wrong status");
    final source = UiQuery.require(editor.submit(frame), "HXON source", AccessibilityRole.TextField);
    UiQuery.click(editor.ui, source);
    editor.submit(frame);
    _ = editor.ui.key(UiEventKind.KeyDown, UiKey.Enter, UiModifier.Control);
    check(editing.accepted.contains("Lakeside") && editing.draft == editing.accepted, "Ctrl+Enter did not apply");
    check(shows("In sync"), "Applied text is not in sync");
    editor.session.document.undo();
    if (editing.draft != editing.accepted) editing.input(editing.accepted);

    // Typing at the caret offers what the schema allows there, and a click writes it.
    final roof = 'roof "Porch" #porch-roof { gutter = }';
    final open = editing.accepted.splitOnceLast("}")?.before ?? editing.accepted;
    final asking = "// é\n" + open + roof + "\n}";
    editing.input(asking);
    editing.code.caret = ("// é\n" + open + 'roof "Porch" #porch-roof { gutter =').codePointCount();
    UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), "half-round", AccessibilityRole.Button));
    check(editing.draft == asking.replace("gutter = }", 'gutter ="half-round" }'), "The suggestion was not written");
    check(editing.code.inserted == editing.code.caret && editing.code.caret != null, "The caret did not follow");
    editing.input(editing.accepted);

    final broken = "// é\n" + editing.accepted.replace("Building ", "Building = ");
    editing.input(broken);
    final root = settle();
    check(!editing.restoredDraft && shows("Draft has errors"), "Wrong text has no error status");
    final line = editing.code.problemLine(broken, editing.draftError) ?? throw Exception("Error has no line");
    check(line.anchor == 5, 'The error is on the wrong line: ${line.anchor}, ${editing.draftError}');
    UiQuery.click(editor.ui, UiQuery.require(root, editing.message, AccessibilityRole.Button));
    editor.submit(frame);
    final field = UiQuery.require(editor.submit(frame), "HXON source", AccessibilityRole.TextField);
    check(field.semantics?.states?.contains(AccessibilityState.Focused) == true, "The error did not lead to the text");
    check(editing.code.showProblem, "The error's line is not selected");
    UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), "Format", AccessibilityRole.Button));
    check(editing.draft == broken && editing.draftError.contains("(byte "), "Format changed text it cannot read");
    editing.input(editing.accepted);
    check(editing.draft == editing.accepted && editing.draftError == "", "Revert left the error");

    final untidy = "// é\n\n\n" + editing.accepted.replace("Building ", "Building    ");
    editing.input(untidy);
    UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), "Format", AccessibilityRole.Button));
    final formatted = editing.draft;
    check(formatted != untidy && formatted.startsWith("// é\n\nBuilding \""), "Format did not lay out the text");
    _ = settle();
    check(editing.draftError == "", 'Formatted text has an error: ${editing.draftError}');
    editing.submit();
    check(editing.accepted == formatted, "Formatted text did not apply");
    UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), "Format", AccessibilityRole.Button));
    check(editing.draft == formatted && editing.status != "", "Format is not stable");
    editor.session.document.undo();
    if (editing.draft != editing.accepted) editing.input(editing.accepted);
    check(editing.accepted == accepted && editing.draft == accepted, "Undo kept the formatted text");
    editor.session.save();
  }
}
