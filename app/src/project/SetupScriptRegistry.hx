package app.project;

import materia.project.scene.ScriptPackageIdentity;
import materia.sim.ui.SetupScript;

/**
 * Compatibility forwarding shim to `materia.sim.ui.SetupScriptRegistry`.
 * Kept while out-of-scope callers migrate imports.
 */
class SetupScriptRegistry {
  public static inline final TWO_ROBOT_SOURCE_SHA256 = materia.sim.ui.SetupScriptRegistry.TWO_ROBOT_SOURCE_SHA256;

  public static function references():Array<String> return materia.sim.ui.SetupScriptRegistry.references();

  public static function provider(reference:String):() -> SetupScript
    return materia.sim.ui.SetupScriptRegistry.provider(reference);

  public static function identity(reference:String):ScriptPackageIdentity
    return materia.sim.ui.SetupScriptRegistry.identity(reference);

  public static function register(reference:String,
      factory:() -> SetupScript, packageIdentity:ScriptPackageIdentity):Void
    materia.sim.ui.SetupScriptRegistry.register(reference, factory, packageIdentity);
}
