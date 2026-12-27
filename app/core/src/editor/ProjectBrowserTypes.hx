package app.core.editor;

import haxeon.ui.icons.IconName;

/** Pure-data row entry displayed in the unified Project Browser panel. */
typedef ProjectBrowserItem = {
  final id:String;
  final label:String;
  final icon:IconName;
  final active:Bool;
  final onSelect:() -> Void;
  /** A short state after the label, such as "Unsaved"; part of the row's accessible name. */
  @:optional final badge:String;
  /** What the row shows on hover. Without one, only a shortened label shows whole. */
  @:optional final hint:String;
  /** Why the row cannot be chosen now, which disables it. */
  @:optional final blocked:String;
}

/** Pure-data section grouping rows inside the unified Project Browser panel. */
typedef ProjectBrowserSection = {
  final id:String;
  final title:String;
  final items:Array<ProjectBrowserItem>;
}
