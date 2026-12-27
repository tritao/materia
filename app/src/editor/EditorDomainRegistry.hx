package app.editor;

import app.editor.bim.ArchitectureDomain;
import app.editor.blueprint.BlueprintDomain;

/** Single runtime registration point for built-in and plugin editor domains. */
class EditorDomainRegistry {
  @:processWide("registered editor domain plugin factories, updated on the editor's thread")
  static final pluginFactories:Array<() -> EditorDomain> = [];

  /** Register an additional `EditorDomain` factory included when creating editor domain sets. */
  public static function registerFactory(escaping factory:() -> EditorDomain):Void
    pluginFactories.push(factory);

  /** Clear dynamically registered plugin domain factories (primarily for tests). */
  public static function resetFactories():Void pluginFactories.truncate(0);

  public static function create():Array<EditorDomain> {
    final domains:Array<EditorDomain> = [
      new BlueprintDomain(),
      new RecipeDomain(),
      new ArchitectureDomain()
    ];
    for (factory in pluginFactories) domains.push(factory());
    return domains;
  }
}
