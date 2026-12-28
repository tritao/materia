package app.workbench;

import app.core.workbench.Workbench.WorkbenchHost;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.scene.EditorScene;
import app.viewport.EditorPerspectiveViewport;

/** App-shell host capability exposing the concrete document session, scene, file operations, and viewport. */
interface EditorWorkbenchHost extends WorkbenchHost {
  public private(set) var session:ProjectDocumentSession;
  public var scene:EditorScene {
    get;
  }
  public private(set) var documents:SceneDocumentController;
  /** Null without a window. */
  @:borrowed public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport>;
}
