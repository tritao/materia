package tests;

import materia.machine.catalog.SupplierLibraries;
import std.fs.Files;
import std.process.Environment;

/**
 * Unified optional-asset contract for external downloaded supplier CAD packs, resolving library
 * roots through `materia.machine.catalog.SupplierLibraries` (`MATERIA_*_ROOT` overrides supported).
 *
 * Fresh checkouts and CI runners without downloaded supplier archives cleanly skip dependent tests
 * with an explicit `SKIP [...]` notice instead of failing with opaque `Err(NotFound)` errors.
 * Set `MATERIA_REQUIRE_OPTIONAL_ASSETS=1` to fail strictly when an optional asset is absent.
 */
class OptionalAssets {
  public static inline final VALLDER_DIR = "build/suppliers/vallder";

  /** True when `relativePath` exists under the repository root and resolves to a live directory. */
  public static function hasDirectory(relativePath:String):Bool {
    final full = TestPaths.of(relativePath);
    return switch Files.metadata(full) {
      case Ok(meta): meta.isDirectory();
      case Err(_): false;
    };
  }

  /** True when `relativePath` exists under the repository root and resolves to a live file. */
  public static function hasFile(relativePath:String):Bool {
    final full = TestPaths.of(relativePath);
    return switch Files.metadata(full) {
      case Ok(meta): !meta.isDirectory();
      case Err(_): false;
    };
  }

  /** True when the optional Vallder STEP supplier pack is installed locally. */
  public static function hasVallderStep():Bool return SupplierLibraries.isInstalled("vallder");

  /**
   * Check whether an optional external file `fullPath` (or repository-relative path) is available
   * for `testName`. Returns `true` when installed; otherwise prints a standardized `SKIP` notice
   * and returns `false` (or throws when `MATERIA_REQUIRE_OPTIONAL_ASSETS=1`).
   */
  public static function requireAbsoluteFile(testName:String, fullPath:String, ?fetchHint:String):Bool {
    final installed = switch Files.metadata(fullPath) {
      case Ok(meta): !meta.isDirectory();
      case Err(_): false;
    };
    if (installed) return true;
    final hint = fetchHint == null ? "" : '; $fetchHint';
    final message = 'optional external asset not installed ($fullPath$hint)';
    if (Environment.variable("MATERIA_REQUIRE_OPTIONAL_ASSETS") == "1") {
      throw '$testName requires $message (MATERIA_REQUIRE_OPTIONAL_ASSETS=1)';
    }
    println('SKIP [$testName]: $message (set MATERIA_REQUIRE_OPTIONAL_ASSETS=1 to fail)');
    return false;
  }

  /**
   * Check whether an optional external file `relativePath` is available for `testName`.
   * Returns `true` when installed; otherwise prints a standardized `SKIP` notice and returns
   * `false` (or throws when `MATERIA_REQUIRE_OPTIONAL_ASSETS=1`).
   */
  public static function requireFile(testName:String, relativePath:String, ?fetchHint:String):Bool {
    return requireAbsoluteFile(testName, TestPaths.of(relativePath), fetchHint);
  }

  /**
   * Check whether the optional Vallder supplier pack is available for `testName`.
   * Returns `true` when installed; otherwise prints a standardized `SKIP` notice and returns
   * `false` (or throws when `MATERIA_REQUIRE_OPTIONAL_ASSETS=1`).
   */
  public static function requireVallder(testName:String):Bool {
    if (hasVallderStep()) return true;
    final message = 'optional external asset not installed (${SupplierLibraries.vallder()})';
    if (Environment.variable("MATERIA_REQUIRE_OPTIONAL_ASSETS") == "1") {
      throw '$testName requires $message (MATERIA_REQUIRE_OPTIONAL_ASSETS=1)';
    }
    println('SKIP [$testName]: $message (set MATERIA_REQUIRE_OPTIONAL_ASSETS=1 to fail)');
    return false;
  }
}
