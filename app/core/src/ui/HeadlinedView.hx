package app.core.ui;

import haxeon.ui.core.View;

/** A view that can show its status line alone, for a card with no room for the rest of it. */
interface HeadlinedView extends View {
  public function headline():View;
}
