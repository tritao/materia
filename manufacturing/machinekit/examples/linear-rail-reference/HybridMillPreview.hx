import machinekit.assembly.AssemblyPreview;
import machinekit.milling.MillXYStageLayout;
import machinekit.motion.LinearRailBlock;
import materia.project.SceneArtifact;

/** Explicit supplier-CAD review build; the ordinary mill remains self contained. */
class HybridMillPreview {
  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machinekit/examples/linear-rail-reference").isOk()) {
      var parent = ({var _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Repository not found";
      root = parent;
    }
    var output = root + "/manufacturing/machinekit/examples/linear-rail-reference/build/";
    var block = LinearRailBlock.metric(BenchMill.RAIL, LinearRailBlock.SUPPLIER);
    var reference = new BenchMill(false, false), layout = MillFramePreview.layout(reference);
    var z = MillFramePreview.zLayout(reference, layout, block);
    var xy = new MillXYStageLayout(layout, z.spindleY, BenchMill.RAIL, block);
    var frame = BenchMillFrame.create(layout, z, xy);
    var assembly = MillFramePreview.concept(reference, frame);
    BallScrewDetailChecks.check(assembly, xy, z);
    var count = 0;
    for (row in assembly.components()) {
      if ((row.component is LinearRailBlock)) {
        var installed = cast(row.component, LinearRailBlock);
        if (installed.drawing != LinearRailBlock.SUPPLIER || installed.spec.designation != BenchMill.RAIL)
          throw 'Carriage ${row.id} must use supplier CAD for ${BenchMill.RAIL}, got ${installed.drawing}/${installed.spec.designation}';
        count++;
      }
    }
    if (count != 12) throw 'Expected twelve supplier carriages, got $count';
    std.fs.Files.write(output + "mill-hybrid.mtrg",
      SceneArtifact.encode(AssemblyPreview.scene(assembly, "mill-hybrid-rail-reference"))).unwrap();
    println('Exported hybrid mill with $count supplier carriages: ' + output + "mill-hybrid.mtrg");
  }
}
