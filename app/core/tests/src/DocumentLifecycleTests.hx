import app.core.editor.ObjectKindRegistry;
import app.core.project.DocumentSessionSurface;
import app.core.ui.SceneSurface;
import app.core.workbench.DocumentLifecycleContributor.DocumentLifecycleContributors;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import haxeon.ui.editing.EditorDocument;
import std.document.DocumentVariant;
import std.json.Json;
import std.json.JsonValue;

/** Saved records survive a session composed without the extension that owns them. */
class DocumentLifecycleTests {
  public static function run():Void {
    final session = RecordsSession();
    final contributors = DocumentLifecycleContributors([]);
    final saved = JsonValue.Text("sensor configuration");

    final loaded = contributors.createDocumentState(session.document, saved, false);
    loaded.bind(session);
    final kept = contributors.documentRecords(session);
    if (kept == null || Json.print(kept) != Json.print(saved)) throw "Unclaimed records were not kept";

    contributors.createDocumentState(session.document, null, false).bind(session);
    if (contributors.documentRecords(session) != null) throw "A replaced document kept the old records";
    session.extensions.dispose();
  }
}

/** A session with extension slots and a document, and nothing else. */
private class RecordsSession implements DocumentSessionSurface {
  public final extensions = ExtensionMap();
  public final resources:ExtensionMap = ExtensionMap();
  public final plugins = EditorPluginBundle.empty();
  public final objectKinds:ObjectKindRegistry = ObjectKindRegistry();
  public var sceneSurface:SceneSurface {
    get throw Exception("No scene");
  }
  public var documentOwner:Null<WorkbenchDocumentOwner> {
    get return null;
  }
  public private(set) var document:EditorDocument = EditorDocument("records");
  public private(set) var path:Null<String> = null;
  public private(set) var projectReference:Null<String> = null;
  public private(set) var generation:Int = 0;
  public private(set) var variant:Null<DocumentVariant> = null;
  public private(set) var externalChangeNotice:Null<String> = null;

  public function new() {}

  public function label():String return "records";
  public function workbenches():WorkbenchRegistry throw Exception("No workbenches");
  public function variantProblem(_source:String):Null<String> return null;
  public function dismissExternalChangeNotice():Void {}
  public function pollFileWatch():Bool return false;
  public function reloadFromDisk():Bool return false;
  public function save(?_file:String):Void {}
}
