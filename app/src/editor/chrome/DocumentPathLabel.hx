package app.editor.chrome;

import haxeon.ui.Length;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/** The document's path in the file bar's remaining width, shortened in the middle; a shortened one shows whole on hover. */
struct DocumentPathLabel implements View {
  final label:MiddleEllipsisText;

  public function new(final value:String) {
    label = MiddleEllipsisText(value, true, TextStyleOverride.text(Length.px(12)));
  }

  public static function documentPath(session:app.project.ProjectDocumentSession):String {
    final path = session.path ?? session.projectReference;
    return (path ?? "Untitled") + (session.isDirty() ? " *" : "");
  }

  public function build(context:BuildContext):ViewRoot
    return Tooltip(label, Text(value), fillAnchor: true, onlyWhenTruncated: true)
      .build(context);
}
