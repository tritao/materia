package app.core.project;

import app.core.workbench.ExtensionSlots.ExtensionKey;

/** Opens the source of a part document. A modeling kit registers one in `session.extensions`. */
interface PartDocumentOpener {
  public function openPart(session:SceneInstallSurface, absolute:Null<String>, source:String):Void;
}

/** Extension slot of a document's `PartDocumentOpener`. */
class PartDocumentOpeners {
  public static final KEY = ExtensionKey<PartDocumentOpener>("project.part-opener",
    raw -> raw as? PartDocumentOpener);
}
