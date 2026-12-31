package app.core.project;

import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneSurface;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import haxeon.ui.editing.EditorDocument;
import std.document.DocumentVariant;

/**
 * Minimal domain-free document session contract exposed by `app-core` to domain UI extensions.
 * Implemented directly by `app.project.ProjectDocumentSession` without adapter wrappers.
 */
interface DocumentSessionSurface {
  public final extensions:ExtensionMap;
  /** What kits keep for the whole session, across replaced documents. Disposed with the session. */
  public final resources:ExtensionMap;
  public final plugins:EditorPluginBundle;
  public final objectKinds:ObjectKindRegistry;
  public var sceneSurface:SceneSurface {
    get;
  }
  public var documentOwner:Null<WorkbenchDocumentOwner> {
    get;
  }
  public private(set) var document:EditorDocument;
  public private(set) var path:Null<String>;
  public private(set) var projectReference:Null<String>;
  public private(set) var generation:Int;
  public private(set) var variant:Null<DocumentVariant>;
  public private(set) var externalChangeNotice:Null<String>;

  public function label():String;
  public function workbenches():WorkbenchRegistry;
  public function variantProblem(source:String):Null<String>;
  public function dismissExternalChangeNotice():Void;
  public function pollFileWatch():Bool;
  public function reloadFromDisk():Bool;
  public function save(?file:String):Void;
}
