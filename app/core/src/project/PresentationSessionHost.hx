package app.core.project;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.presentation.AssemblyPresentation;
import materia.project.presentation.PresentationEdits.AuthoredPresentation;

/**
 * The generated, authored, and merged presentation of one document. An assembly kit registers one per session in
 * `session.extensions`; without it `NoPresentationSessionHost` answers.
 */
interface PresentationSessionHost {
  /** The presentation shown: the generated one with the authored edits merged in. */
  public var current(get, never):Null<AssemblyPresentation>;
  public var authored(get, never):Null<AuthoredPresentation>;

  public function adoptGenerated(value:Null<AssemblyPresentation>):Void;
  public function adoptAuthored(value:Null<AuthoredPresentation>):Void;
  public function setCurrent(value:Null<AssemblyPresentation>):Void;
}

/** Extension slot of a document's `PresentationSessionHost`. */
class PresentationSessionHosts {
  public static final KEY = ExtensionKey<PresentationSessionHost>("assembly.presentation-host",
    raw -> raw as? PresentationSessionHost);

  public static function of(session:DocumentSessionSurface):PresentationSessionHost
    return session.extensions.get(KEY) ?? NoPresentationSessionHost();
}

/** The host of a document whose extensions include no assembly kit. */
class NoPresentationSessionHost implements PresentationSessionHost {
  public function new() {}

  public var current(get, never):Null<AssemblyPresentation>;
  public var authored(get, never):Null<AuthoredPresentation>;

  function get_current():Null<AssemblyPresentation> return null;
  function get_authored():Null<AuthoredPresentation> return null;

  public function adoptGenerated(value:Null<AssemblyPresentation>):Void {}
  public function adoptAuthored(value:Null<AuthoredPresentation>):Void {}
  public function setCurrent(value:Null<AssemblyPresentation>):Void {}
}
