package app.project;

import materia.project.scene.ScriptPackageIdentity;
import materia.project.scene.ScriptSourceManifest;
import materia.project.scene.Sha256Digest;
import materia.sim.ui.SetupScript;
import materia.sim.ui.TwoRobotSetupScript;

/** Explicit allow-list of compiled, unsandboxed Haxe setup scripts. */
class SetupScriptRegistry {
  public static inline final TWO_ROBOT_SOURCE_SHA256 = ScriptSourceManifest.TWO_ROBOT_SHA256;
  @:processWide("explicit allow-list of compiled setup script providers registered on the main thread")
  static final providers:Map<String, Void -> SetupScript> = builtins();
  @:processWide("explicit allow-list of compiled setup script package identities registered on the main thread")
  static final identities:Map<String, ScriptPackageIdentity> = builtinIdentities();
  static function builtinIdentities():Map<String, ScriptPackageIdentity> {
    final result = Map<String, ScriptPackageIdentity>();
    result.set(TwoRobotSetupScript.REFERENCE,
      {packageId: "materia.examples", packageVersion: "1", sourceSha256: TWO_ROBOT_SOURCE_SHA256});
    return result;
  }
  static function builtins():Map<String, Void -> SetupScript> {
    final result = Map<String, Void -> SetupScript>();
    result.set(TwoRobotSetupScript.REFERENCE, () -> TwoRobotSetupScript());
    return result;
  }
  public static function references():Array<String> {
    final result = [for (key in providers.keys()) key];
    std.Comparison.sort(result);
    return result;
  }
  public static function provider(reference:String):() -> SetupScript {
    final result = providers.get(reference);
    if (result == null) throw 'Unknown setup script "$reference"';
    return result;
  }
  public static function identity(reference:String):ScriptPackageIdentity {
    final result = identities.get(reference);
    if (result == null) throw 'Unknown setup script identity "$reference"';
    return {packageId: result.packageId, packageVersion: result.packageVersion, sourceSha256: result.sourceSha256};
  }
  /** Register or replace an explicitly allowed compiled Haxe setup provider. */
  public static function register(reference:String,
      factory:() -> SetupScript, packageIdentity:ScriptPackageIdentity):Void {
    if (reference == null || reference.trim() == ""
      || factory == null || packageIdentity == null || packageIdentity.packageId.trim() == ""
      || packageIdentity.packageVersion.trim() == ""
      || !Sha256Digest.isHex(packageIdentity.sourceSha256)) {
      throw "Invalid setup script registration";
    }
    providers.set(reference, factory);
    identities.set(reference,
      {
        packageId: packageIdentity.packageId,
        packageVersion: packageIdentity.packageVersion,
        sourceSha256: packageIdentity.sourceSha256
      });
  }
}
