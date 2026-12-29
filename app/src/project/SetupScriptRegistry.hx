package app.project;

import materia.project.scene.ScriptPackageIdentity;
import materia.project.scene.ScriptSourceManifest;
import materia.project.scene.Sha256Digest;
import materia.sim.ui.SetupScript;
import materia.sim.ui.TwoRobotSetupScript;

private typedef SetupScriptEntry = {
  final factory:() -> SetupScript;
  final identity:ScriptPackageIdentity;
}

/** Explicit allow-list of compiled, unsandboxed Haxe setup scripts. */
class SetupScriptRegistry {
  public static inline final TWO_ROBOT_SOURCE_SHA256 = ScriptSourceManifest.TWO_ROBOT_SHA256;
  @:processWide("explicit allow-list of compiled setup script providers and identities registered on the main thread")
  static final scripts:Map<String, SetupScriptEntry> = builtins();
  static function builtins():Map<String, SetupScriptEntry> {
    final result = Map<String, SetupScriptEntry>();
    result.set(TwoRobotSetupScript.REFERENCE, {
      factory: () -> TwoRobotSetupScript(),
      identity: {packageId: "materia.examples", packageVersion: "1", sourceSha256: TWO_ROBOT_SOURCE_SHA256}
    });
    return result;
  }
  public static function references():Array<String> {
    final result = [for (key in scripts.keys()) key];
    std.Comparison.sort(result);
    return result;
  }
  public static function provider(reference:String):() -> SetupScript {
    final entry = scripts.get(reference);
    if (entry == null) throw 'Unknown setup script "$reference"';
    return entry.factory;
  }
  public static function identity(reference:String):ScriptPackageIdentity {
    final entry = scripts.get(reference);
    if (entry == null) throw 'Unknown setup script identity "$reference"';
    final result = entry.identity;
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
    scripts.set(reference, {
      factory: factory,
      identity: {
        packageId: packageIdentity.packageId,
        packageVersion: packageIdentity.packageVersion,
        sourceSha256: packageIdentity.sourceSha256
      }
    });
  }
}
