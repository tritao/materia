package app.persistence;

import app.persistence.DesignProject;
import app.persistence.ProjectDeltas.ProjectSaveData;

/** What a document session knows of its design project and of saving it, for kits that build on projects. */
interface ProjectSessionSource {
  /** The design project that links the open document, or null. */
  public var designProject:Null<DesignProject> {
    get;
  }
  /** What saving the generated project to `destination` would write. */
  public function projectSaveData(destination:String):ProjectSaveData;
}
