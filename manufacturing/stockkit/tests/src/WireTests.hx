import spatialkit.Vec3;
import stockkit.CutMove;
import stockkit.Stock;
import stockkit.StockLattice;
import stockkit.WireSweep;
import toolpathkit.path.Provenance;
import toolpathkit.tool.CutterProfile;
import toolpathkit.tool.Tool;

class WireTests {
  public static function run():Void {
    var tool = Tool.shaped(1, 0, CutterProfile.flat(0.001, 0.01));
    var g = toolpathkit.geometry.PathGeometry.Ruled(Line(new Vec3(0, 0, 0), new Vec3(1, 0, 0)),
      Line(new Vec3(0, 0, 1), new Vec3(1, 0, 1)));
    var rejected = "";
    try Stock.sweepMotion(tool, Path(g), Z, 0, 0) catch (error:Exception) rejected = '$error';
    Assert.check(rejected.contains("CutMotion.Wire"), "point stock sweeps cannot silently choose a wire face");
    var program = new toolpathkit.path.ToolpathProgram([
      toolpathkit.path.ToolpathOp.Move(Cut, g, 0.01, 0, Provenance.cam(7))
    ],
      new toolpathkit.tool.ToolLibrary(),
      [
        new toolpathkit.setup.Setup("wire",
          new Vec3(0, 0, 0),
          null,
          new toolpathkit.setup.WireFrame(new Vec3(0, 0, 0), new Vec3(1, 0, 0), new Vec3(0, 1, 0), 0, 1))
      ]);
    rejected = "";
    try stockkit.CutMoves.fromProgram(program) catch (error:Exception) rejected = '$error';
    Assert.check(rejected.contains("cam:7") && rejected.contains("swept slabs"),
      "stock conversion refuses wire paths with provenance even before a tool change");
    var wire = new WireSweep(new Vec3(-0.001, -0.001, 0.005),
      new Vec3(0.011, -0.001, 0.005),
      new Vec3(-0.001, 0.011, 0.005),
      new Vec3(0.011, 0.011, 0.005),
      0.00025);
    var move = new CutMove(tool, Wire(wire), Cut, 0, new Provenance(1, 1, 0));
    var spans = Stock.sweepMotion(tool, move.motion, Z, 0.005, 0.005);
    Assert.check(spans.length == 1, "wire sweep returns one interval");
    Assert.near(spans[0].lo, 0.00475, "wire lower kerf face");
    Assert.near(spans[0].hi, 0.00525, "wire upper kerf face");
    var lattice = StockLattice.covering(0, 0, 0, 0.01, 0.01, 0.01, 0.001);
    var stock = Stock.box(lattice, 0, 0, 0, 0.01, 0.01, 0.01);
    stock.setThreads(1);
    var report = stock.cut([move]);
    Assert.check(std.Int64.compare(report.changedRays, std.Int64.ofInt(0)) > 0, "wire cut reports changed rays");
    Assert.check(stock.history.length == 1, "wire cut keeps move history");
    var pieces = stock.components();
    Assert.check(pieces.length == 2, "sub-grid kerf separates two pieces");
    Assert.near(pieces[0].volume + pieces[1].volume, stock.volume(), "piece volume sum");
    var revisions = stock.tileRevisions();
    var meshes = stock.contourComponents();
    Assert.check(meshes.length == 2, "both pieces have separate preview contours");
    var lower = false, upper = false;
    for (entry in meshes) {
      for (k in 0...entry.mesh.vertexCount) {
        var z = entry.mesh.positions.getFloat(k * 12 + 8);
        lower = lower || Math.abs(z - 0.00475) < 1e-8;
        upper = upper || Math.abs(z - 0.00525) < 1e-8;
        Assert.check(z <= 0.00475001 || z >= 0.00524999, "component preview leaves thin kerf open");
      }
    }
    Assert.check(lower && upper, "component preview shows both kerf faces");
    Assert.near(stock.volume(), pieces[0].volume + pieces[1].volume, "component preview preserves stock");
    var after = stock.tileRevisions();
    for (i in 0...revisions.length) Assert.check(revisions[i] == after[i], "component preview preserves revisions");
    var snapshot = stock.snapshot();
    var removed = stock.retainPoint(new Vec3(0.002, 0.002, 0.002));
    Assert.check(removed > 0 && stock.components().length == 1, "fixture anchor keeps one piece");
    Assert.check(stock.history[0] == move, "retaining pieces preserves provenance");
    stock.restore(snapshot);
    Assert.check(stock.components().length == 2, "snapshot restores offcut");
    for (piece in pieces) {
      stock.restore(snapshot);
      stock.retainComponent(piece.id);
      Assert.near(stock.volume(), piece.volume, "offcut exported separately");
    }
    stock.restore(snapshot);
    var refused = false;
    try stock.retainPoint(new Vec3(0.005, 0.005, 0.005)) catch (_:Exception) refused = true;
    Assert.check(refused && stock.components().length == 2, "anchor in kerf refused without mutation");
    stock.retainComponents([pieces[1].id, pieces[0].id, pieces[1].id]);
    Assert.near(stock.volume(), pieces[0].volume + pieces[1].volume, "duplicate IDs retain the exact material union");
    var originalRevisions = stock.tileRevisions();
    stock.retainComponents([for (piece in stock.components()) piece.id]);
    var keptRevisions = stock.tileRevisions();
    for (i in 0...originalRevisions.length)
      Assert.check(originalRevisions[i] == keptRevisions[i], "keeping all components preserves preview revisions");
    refused = false;
    try stock.retainComponents([pieces[0].id, 999]) catch (_:Exception) refused = true;
    Assert.check(refused && stock.components().length == 2, "invalid member refuses the entire component union");
    stock.retainComponents([pieces[1].id, pieces[1].id]);
    Assert.near(stock.volume(), pieces[1].volume, "union can retain just one offcut");
    Assert.check(stock.history.length == 1 && stock.history[0] == move, "union preserves wire history and provenance");
    stock.restore(snapshot);
    var allVolume = stock.volume();
    Assert.near(stock.retainComponents([]), allVolume, "empty component selection returns all discarded Z volume");
    Assert.check(stock.components().length == 0, "empty component selection clears all material");
    stock.restore(snapshot);
    Assert.check(stock.components().length == 2, "snapshot restores material after union extraction");
    var grouped = stock.componentGroups();
    Assert.check(grouped.length == 2 && grouped[0].length == 1 && grouped[1].length == 1,
      "geometry grouping preserves a fully severed kerf");
    Assert.check(stock.certifiesMaterialSegment(Z, new Vec3(0.002, 0.002, 0.002), 0.003),
      "source and wire history certify retained interior material");
    Assert.check(!stock.certifiesMaterialSegment(Z, new Vec3(0.002, 0.002, 0.004), 0.006),
      "material path cannot cross the wire kerf");
    refused = false;
    try stock.componentGroups(0) catch (_:Exception) refused = true;
    Assert.check(refused && stock.components().length == 2, "exhausted grouping refuses without changing material");
    var fringe = Stock.box(lattice, 0.0001, 0, 0, 0.0002, 0.01, 0.01);
    var fragments = fringe.components();
    Assert.check(fragments.length > 1 && fringe.volume() == 0, "union fixture contains only transverse intervals");
    fringe.retainComponents([for (i in 0...fragments.length) if (i % 2 == 0) fragments[i].id]);
    Assert.check(fringe.components().length == ((fragments.length + 1) >> 1) && fringe.volume() == 0,
      "component union keeps transverse fragments without assigning artificial mass");
    fringe.dispose();
    var rounded = Stock.box(lattice, 0, 0, 0, 0.01, 0.01, 0.01);
    var front = new WireSweep(new Vec3(-0.001, -0.001, 0.005),
      new Vec3(-0.001, 0.011, 0.005),
      new Vec3(0.0096, -0.001, 0.005),
      new Vec3(0.0096, 0.011, 0.005),
      0.0006);
    rounded.cut([new CutMove(tool, Wire(front), Cut, 0, new Provenance(1, 2, 0))]);
    var raw = rounded.components(), physical = rounded.componentGroups();
    Assert.check(raw.length == 22 && physical.length == 2, "geometry proof attaches all rounded-front fringes");
    var lowerIDs = [for (part in raw) if (part.max.z < 0.005) part.id];
    Assert.check(physical[0].join(",") == lowerIDs.join(","), "SDK group exposes exact raw IDs for union extraction");
    var saved = rounded.snapshot();
    rounded.retainComponents(lowerIDs);
    Assert.check(rounded.componentGroups().length == 1 && rounded.components().length == 11,
      "retained main piece keeps all ten fringes under its discard masks");
    Assert.check(!rounded.certifiesMaterialSegment(Z, new Vec3(0.002, 0.002, 0.008), 0.009),
      "discarded material cannot become ghost support");
    rounded.restore(saved);
    Assert.check(rounded.certifiesMaterialSegment(Z, new Vec3(0.002, 0.002, 0.008), 0.009)
      && rounded.componentGroups().length == 2,
      "snapshot restores both source history and discard masks");
    saved.dispose();
    rounded.dispose();
    snapshot.dispose();
    stock.dispose();
    println("Wire sweep and component tests passed");
  }
}
