package app.editor;

import haxeon.ui.Length;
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

  public function new(value:String) {
    this.value = value;
    label = new MiddleEllipsisText(value, true, TextStyleOverride.text(Length.px(12)));
  }

  public static function documentPath(session:app.ProjectDocumentSession):String {
    var path = session.path == null ? session.projectReference : session.path;
    return (path == null ? "Untitled" : path) + (session.isDirty() ? " *" : "");
  }

  public function build(context:BuildContext):ViewRoot
    return new Tooltip(label, new Text(value), fillAnchor: true, onlyWhenTruncated: true)
      .build(context);
}
