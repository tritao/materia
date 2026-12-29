package materia.machine.testing;

import materia.machine.catalog.HzMotionCatalog;
import materia.machine.catalog.SupplierLibraries;
import materia.machine.milling.ZppComponent;
import materia.machine.motion.HgReferenceData;

/**
 * Checks whether optional, git-ignored external supplier STEP assets are installed in the local supplier libraries.
 * Tests use this to run every offline assertion hermetically while skipping only vendor-STEP-dependent checks when
 * those external files are absent (matching `ErobActuatorTests` and `SealedScaleStepTests`).
 */
class SupplierCadAvailability {
  public static function hasHzMotion(models:Array<String>, testLabel:String):Bool {
    final root = SupplierLibraries.hzmotion();
    for (model in models) {
      final sha = HzMotionCatalog.cadAsset(model).sha256;
      final path = SupplierLibraries.asset(root, sha);
      if (!std.fs.Files.metadata(path).isOk()) {
        println('$testLabel: skipped, HZMotion $model STEP is missing at $path (python3 tools/suppliers/hzmotion_cad.py, or set MATERIA_HZMOTION_ROOT)');
        return false;
      }
    }
    return true;
  }

  public static function hasHg(models:Array<String>, testLabel:String):Bool {
    final root = SupplierLibraries.hg();
    for (model in models) {
      final sha = HgReferenceData.hash(model);
      final path = SupplierLibraries.asset(root, sha);
      if (!std.fs.Files.metadata(path).isOk()) {
        println('$testLabel: skipped, HG reference $model STEP is missing at $path (python3 tools/suppliers/hg.py --prepare, or set MATERIA_HG_REFERENCE)');
        return false;
      }
    }
    return true;
  }

  public static function hasZpp(models:Array<String>, testLabel:String):Bool {
    for (model in models) {
      final path = ZppComponent.directory() + "/" + model + ".stp";
      if (!std.fs.Files.metadata(path).isOk()) {
        println('$testLabel: skipped, ZPP $model STEP is missing at $path (python3 tools/suppliers/zppcnc.py --prepare, or set MATERIA_ZPP_ROOT)');
        return false;
      }
    }
    return true;
  }
}
