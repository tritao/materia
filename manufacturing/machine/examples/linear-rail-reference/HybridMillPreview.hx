import materia.machine.assembly.AssemblyPreview;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.motion.LinearRailBlock;
import materia.project.SceneArtifact;

/** Explicit supplier-CAD review build; the ordinary mill remains self contained. */
class HybridMillPreview {
  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/manufacturing/machine/examples/linear-rail-reference").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Repository not found";
      root = parent;
    }
    final output = root + "/manufacturing/machine/examples/linear-rail-reference/build/";
    final block = LinearRailBlock.metric(BenchMill.RAIL, LinearRailBlock.SUPPLIER);
    final reference = BenchMill(false, false);
    final layout = MillFramePreview.layout(reference);
    final z = MillFramePreview.zLayout(reference, layout, block);
    final xy = MillXYStageLayout(layout, z.spindleY, BenchMill.RAIL, block);
    final frame = BenchMillFrame.create(layout, z, xy);
    final assembly = MillFramePreview.concept(reference, frame);
    BallScrewDetailChecks.check(assembly, xy, z);
    var count = 0;
    for (row in assembly.components()) {
      if ((row.component is LinearRailBlock)) {
        final installed = cast(row.component, LinearRailBlock);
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
