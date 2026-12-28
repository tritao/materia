package tests;

import app.Main.ReferenceEditorApp;
import app.project.TabSessionController;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import machinekit.component.ComponentRegistry;
import machinekit.component.MachineKitComponents;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionState;
import projectkit.authoring.ProjectFiles;
import std.fs.Files;
import std.fs.TempDir;
import supplier.Shim;

/** A host-supplied recipe edited through the editor's inspector, then saved and reopened. */
class ProviderEditorTests {
  static inline final SOURCE =
    'assembly "Supplied" {
  version = 1
  recipe "shim" "test.provider-isolation" #b1 { version = 1 }
  shimType "Shim" #a1 { size = 10mm }
  shim "Only" #c1 { type = "a1" }
}
';

  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function volume(editor:ReferenceEditorApp, expected:Float, when:String):Void {
    final project = editor.session.mechanical ?? throw Exception('$when: assembly is not open');
    final actual = project.current.occurrenceInstance("c1").shape().volume();
    check(Math.abs(actual - expected) < 1e-6, '$when: expected volume $expected, got $actual');
  }

  public static function run():Void {
    final registry = ComponentRegistry();

    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/shim.project.hxon";
    final path = directory + "/shim.hxon";
    _ = ProjectFiles.create(manifest, "Shim", "Shim", "shim.hxon", SOURCE).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final frame = LayoutFrame(1320, 1400);
    function host(?startup:String):ReferenceEditorApp return ReferenceEditorApp(fonts, directory + "/workspace.json",
      null,
      {projectPath: startup, configureSession: session -> RecipeSessionState.setRegistry(session, registry)});

    final editor = host(manifest);
    defer editor.dispose();
    check(editor.documents.error?.contains(Shim.ID) == true && editor.session.mechanical == null,
      "Missing launch provider was not reported: " + editor.documents.error);
    check(Files.readText(path).unwrap() == SOURCE, "Failed launch changed the source");
    editor.documents.dismissError();
    registry.register(Shim.recipe(10, "alpha", true));
    editor.documents.requestOpenPath(manifest);
    final session = editor.session;
    final project = session.mechanical ?? throw Exception("Fixture did not open: " + editor.documents.error);
    final initial = project.current.source;
    volume(editor, 1000, "Opened");

    function click(label:String):Void {
      editor.submit(frame);
      UiQuery.click(editor.ui, UiQuery.require(editor.submit(frame), label,
        label == "size (mm)" ? AccessibilityRole.TextField : AccessibilityRole.Button));
      editor.submit(frame);
    }
    session.scene.select("recipe:c1");
    function stageSize():Void {
      click("Edit component");
      click("size (mm)");
      editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
      editor.ui.text(UiEventKind.TextInput, "12");
      editor.submit(frame);
      editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
      editor.submit(frame);
    }
    stageSize();
    check(session.recipeDraft?.hasChanges() == true,
      "Text submit did not stage a change: " + UiQuery.labels(editor.submit(frame)));
    check(project.current.source == initial, "A staged override changed the assembly before Apply");
    click("Cancel");
    check(project.current.source == initial && !session.document.canUndo && !session.isDirty(),
      "Cancel changed history");
    stageSize();
    click("Apply");

    final edited = project.current.source;
    check(edited != initial && session.isDirty(), "Override was not applied: " + session.placementError);
    volume(editor, 1440, "Applied");
    check(session.document.undo() && project.current.source == initial && !session.document.canUndo
      && !session.isDirty(), "Override must undo as one edit");
    volume(editor, 1000, "Undone");
    check(session.document.redo() && project.current.source == edited, "Redo");
    volume(editor, 1440, "Redone");

    // A built-in outside this selection must fail even though it exists globally.
    final motor = directory + "/motor.hxon";
    final motorText = Embed.text("../../../templates/motor.assembly.hxon");
    Files.writeText(motor, motorText).unwrap();
    TabSessionController.openPathInNewTab(editor, motor);
    check(editor.documents.error?.contains("machinekit.motion.nema-stepper") == true,
      "Restricted tab opened a built-in outside its selection: " + editor.documents.error);
    check(editor.session == session && session.isDirty() && session.document.canUndo
      && project.current.source == edited && Files.readText(motor).unwrap() == motorText,
      "A missing provider changed the active revision or file");
    editor.documents.dismissError();
    final defaults = MachineKitComponents.defaultRegistry();
    registry.register(defaults.byId("machinekit.motion.nema-stepper"));
    registry.register(defaults.byId("machinekit.assembly.motor-plate"));
    TabSessionController.openPathInNewTab(editor, motor);
    check(editor.session != session && editor.session.mechanical != null, "Retry failed: " + editor.documents.error);
    TabSessionController.switchTab(editor, 0);
    check(editor.session == session, "Lost original tab on retry");
    final restored = host();
    defer restored.dispose();
    restored.restoreLiveState(editor.liveState());
    check(restored.session.isDirty() && restored.session.canSaveRecipeAssembly(),
      "Lost project context on live restore");
    volume(restored, 1440, "Restored unsaved revision");
    TabSessionController.switchTab(restored, 1);
    check(restored.session.path == motor && restored.session.mechanical != null, "Lost inactive tab on restore");
    session.save();
    final saved = edited.document.source;
    check(!session.isDirty() && Files.readText(path).unwrap() == saved, "Save");

    final reopened = host();
    defer reopened.dispose();
    reopened.documents.requestOpenPath(manifest);
    final again = reopened.session.mechanical ?? throw Exception("Reopen failed: " + reopened.documents.error);
    check(again.current.source.document.source == saved
      && again.current.source.values("c1").unwrap().number("size") == 12, "Override did not persist");
    volume(reopened, 1440, "Reopened");
  }
}
