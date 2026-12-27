package app.editor;

import app.editor.bim.ArchitectureDomain;
import app.editor.blueprint.BlueprintDomain;
/** Single runtime registration point for all editor domains. */
class EditorDomainRegistry {
  public static function create():Array<EditorDomain> {
    var domains:Array<EditorDomain> = [];
    domains.push(new BlueprintDomain());
    domains.push(new RecipeDomain());
    domains.push(new ArchitectureDomain());
    return domains;
  }
}
