package app.core.editor;

import haxeon.ui.icons.IconName;

/** Action button descriptor contributed by an `ObjectKindProvider` to the generic Inspector panel. */
struct ObjectKindAction {
  public final key:String;
  public final commandId:String;
  public final label:String;
  public final icon:IconName;
  public final group:Null<String> = null;
}
