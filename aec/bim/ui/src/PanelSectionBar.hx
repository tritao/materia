package materia.bim.ui;

import app.core.ui.StudioPanel;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;

/** `StudioPanel.sectionBar` for panels that take their theme tokens from the build context. */
internal struct PanelSectionBar implements View {
  final title:String;

  public function new(title:String) this.title = title;

  public function build(context:BuildContext):ViewRoot
    return StudioPanel.sectionBar(title, context.theme.tokens).build(context);
}
