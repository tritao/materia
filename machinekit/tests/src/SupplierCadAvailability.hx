import machinekit.assembly.HzMotionCatalog;
import machinekit.catalog.SupplierLibraries;
import machinekit.motion.HgReferenceData;

/**
 * Checks whether optional, git-ignored external supplier STEP assets are installed in the local supplier libraries.
 * Tests use this to run every offline assertion hermetically while skipping only vendor-STEP-dependent checks when
 * those external files are absent (matching `ErobActuatorTests` and `SealedScaleStepTests`).
 */
class SupplierCadAvailability {
  public static function hasHzMotion(models:Array<String>, testLabel:String):Bool {
    var root = SupplierLibraries.hzmotion();
    for (model in models) {
      var sha = HzMotionCatalog.cadAsset(model).sha256;
      var path = SupplierLibraries.asset(root, sha);
      if (!std.fs.Files.metadata(path).isOk()) {
        println('$testLabel: skipped, HZMotion $model STEP is missing at $path (python3 tools/suppliers/hzmotion_cad.py, or set MATERIA_HZMOTION_ROOT)');
        return false;
      }
    }
    return true;
  }

  public static function hasHg(models:Array<String>, testLabel:String):Bool {
    var root = SupplierLibraries.hg();
    for (model in models) {
      var sha = HgReferenceData.hash(model);
      var path = SupplierLibraries.asset(root, sha);
      if (!std.fs.Files.metadata(path).isOk()) {
        println('$testLabel: skipped, HG reference $model STEP is missing at $path (python3 tools/suppliers/hg.py --prepare, or set MATERIA_HG_REFERENCE)');
        return false;
      }
    }
    return true;
  }
}
