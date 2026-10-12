package app;

import sys.FileSystem;

/** The public application surfaces run the physical stock-handling acceptance check. */
class BendingHandlingTests {
  public static function main():Void {
    var root = Sys.getCwd();
    while (!FileSystem.exists(root + "/machinekit/examples/press-brake/materia.handling.project.json")) {
      var parent = haxe.io.Path.directory(root);
      if (parent == root || parent.length == 0) throw "Could not locate Materia repository";
      root = parent;
    }
    Sys.setCwd(root);
    ProjectSourceTests.checkBendingHandling(root);
    Sys.println("Bending handling tests passed");
  }
}
