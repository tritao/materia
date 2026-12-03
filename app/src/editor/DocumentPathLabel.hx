package app.editor;

import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/** The document's path in the file bar's remaining width, shortened in the middle; a shortened one shows whole on hover. */
class DocumentPathLabel implements View {
  final value:String;
  final label:MiddleEllipsisText;

  /** Whether the last layout had to shorten the path. */
  public var truncated(get, never):Bool;

  public function new(value:String) {
    this.value = value;
    label = new MiddleEllipsisText("document-path", value, true, TextStyleOverride.text(12));
  }

  function get_truncated():Bool return label.truncated;

  public static function documentPath(session:app.ProjectDocumentSession):String {
    var path = session.path == null ? session.projectReference : session.path;
    return (path == null ? "Untitled" : path) + (session.isDirty() ? " *" : "");
  }

  public function body(context:BuildContext):ViewRoot
    return new Tooltip("document-path-full", label, new Text(value), fillAnchor: true, showWhen: () -> label.truncated)
      .build(context);
}
