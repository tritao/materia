import machinekit.catalog.RepositoryRoot;
import machinekit.catalog.SupplierLibraries;

/** Finding the repository root (and the supplier libraries in it) from any working directory. */
class RepositoryRootTests {
  static var passed = 0;

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
    passed++;
  }

  static function same(a:Null<String>, b:Null<String>, message:String):Void check(a == b,
    message + ": " + a + " vs " + b);

  static function directories(path:String):Void {
    var parent = ({var _p = std.fs.Path.of(path).parent();
    _p == null ? "" : _p.toString();
    });
    if (parent != path && parent != "" && !std.fs.Files.metadata(parent).isOk()) directories(parent);
    if (!std.fs.Files.metadata(path).isOk()) std.fs.Files.createDirectory(path).unwrap();
  }

  public static function main():Void {
    var tmp = std.process.Environment.variable("TMPDIR");
    if (tmp == null || tmp == "") tmp = "/tmp";
    var base = tmp + "/materia-root-test-" + std.process.Environment.id();
    var fake = base + "/fake";
    var deep = fake + "/manufacturing/machinekit/examples/hobber/build/run";
    var outside = base + "/outside/a/b";
    directories(fake + "/" + RepositoryRoot.marker);
    directories(deep);
    directories(outside);
    var home = std.fs.Files.workingDirectory().toString();
    var savedRoot = std.process.Environment.variable("MATERIA_ROOT");
    try {
      // search: nearest directory at or above the start that holds the marker.
      same(RepositoryRoot.search(deep), fake, "found from deep inside the repository");
      same(RepositoryRoot.search(fake), fake, "found at the root itself");
      same(RepositoryRoot.search(deep + "/"), fake, "a trailing slash does not matter");
      same(RepositoryRoot.search(outside), null, "nothing found outside any repository");
      same(RepositoryRoot.search(""), null, "an empty start finds nothing");
      same(RepositoryRoot.search(null), null, "a null start finds nothing");
      // a nearer marker wins over a farther one
      directories(deep + "/inner/" + RepositoryRoot.marker);
      same(RepositoryRoot.search(deep + "/inner"), deep + "/inner", "the nearest marker wins");

      // find: MATERIA_ROOT wins, else the checkout that holds the program, else the working directory's.
      std.process.Environment.setVariable("MATERIA_ROOT", "/somewhere/explicit");
      RepositoryRoot.reset();
      same(RepositoryRoot.find(), "/somewhere/explicit", "MATERIA_ROOT wins");
      same(RepositoryRoot.path("build/suppliers/x"), "/somewhere/explicit/build/suppliers/x", "path joins it");
      std.process.Environment.setVariable("MATERIA_ROOT", "");
      std.fs.Files.setWorkingDirectory(deep).unwrap();
      RepositoryRoot.reset();
      var fromProgram = RepositoryRoot.find();
      check(fromProgram != null && fromProgram != fake
        && std.fs.Files.metadata(fromProgram + "/" + RepositoryRoot.marker).isOk(),
        "the checkout holding the program wins over the working directory's");
      // the result is cached: moving away does not change it until reset
      std.fs.Files.setWorkingDirectory(outside).unwrap();
      same(RepositoryRoot.find(), fromProgram, "the search result is kept");

      // The supplier libraries follow it, and their own overrides still win.
      std.process.Environment.setVariable("MATERIA_ROOT", fake);
      RepositoryRoot.reset();
      same(SupplierLibraries.hzmotion(),
        fake + "/build/suppliers/hzmotion",
        "hzmotion library inside the root");
      same(SupplierLibraries.yuheng(), fake + "/build/suppliers/yuheng", "yuheng library too");
      std.process.Environment.setVariable("MATERIA_HZMOTION_ROOT", "/data/hz");
      same(SupplierLibraries.hzmotion(), "/data/hz", "the library's own variable wins");
      std.process.Environment.setVariable("MATERIA_HZMOTION_ROOT", "");
      std.process.Environment.setVariable("MATERIA_ZPP_ROOT", "");
      same(machinekit.milling.ZppComponent.directory().indexOf("/build/suppliers/zppcnc") > 0
        && machinekit.milling.ZppComponent.directory().startsWith(fake)
        ? "ok" : machinekit.milling.ZppComponent.directory(),
        "ok",
        "zpp library inside the found root");
      std.process.Environment.setVariable("MATERIA_HG_REFERENCE", "");
      same(machinekit.catalog.SupplierLibraries.hg(),
        fake + "/build/suppliers/vallder/hg-reference",
        "HG reference inside the found root");
    } catch (error:Exception) {
      std.fs.Files.setWorkingDirectory(home).unwrap();
      std.process.Environment.setVariable("MATERIA_ROOT", savedRoot == null ? "" : savedRoot);
      throw error;
    }
    std.fs.Files.setWorkingDirectory(home).unwrap();
    std.process.Environment.setVariable("MATERIA_ROOT", savedRoot == null ? "" : savedRoot);
    println("repository root tests: " + passed + " checks passed");
  }
}
