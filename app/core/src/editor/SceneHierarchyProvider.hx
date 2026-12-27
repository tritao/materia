package app.core.editor;

import haxeon.ui.icons.IconName;

typedef SceneHierarchyGroup = {
  final label:String;
  final path:String;
  final kind:String;
  final icon:IconName;
  final defaultExpanded:Bool;
  final unitLabel:String;
}

typedef SceneHierarchySnapshot = {
  final groups:Map<String, SceneHierarchyGroup>;
  final children:Map<String, Array<String>>;
  final parents:Map<String, String>;
  final shortLabels:Map<String, String>;
  final rootOrder:Array<String>;
}

/** Domain-specific tree grouping provider for EditorSceneTree (e.g. architecture, assemblies, future domains). */
interface SceneHierarchyProvider {
  public function build(objectIds:Array<String>, labelOf:(String) -> String):Null<SceneHierarchySnapshot>;
}
