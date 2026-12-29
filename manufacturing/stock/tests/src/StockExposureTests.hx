import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockExposure.StockExposureLimit;
import materia.stock.StockLattice;
import materia.stock.WireSweep;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;

class StockExposureTests {
  public static function run():Void {
    final stock = Stock.box(StockLattice.covering(0, 0, 0, 0.01, 0.01, 0.01, 0.001), 0, 0, 0, 0.01, 0.01, 0.01);
    stock.setThreads(1);
    defer stock.dispose();
    final a = Vec3(0.005, -0.005, 0.005);
    final b = Vec3(0.005, 0.015, 0.005);
    final before = stock.volume();
    final revisions = stock.tileRevisions();
    var contact = stock.segmentExposure(a, b);
    Assert.check(contact.axis == Y && contact.intervals.length == 1, "Exposure chooses the wire's dominant grid");
    Assert.near(contact.coveredLength, 0.01, "Axial material length is clipped to stock");
    Assert.near(contact.gridMargin, 0.001 / Math.sqrt(2), "Exposure reports dexel transverse resolution");
    Assert.check(contact.work > 0 && contact.work <= 100000, "Exposure reports bounded work");
    Assert.check(stock.volume() == before && stock.history.length == 0,
      "Exposure does not remove or record material");
    Assert.check(revisions.join(",") == stock.tileRevisions().join(","), "Exposure leaves tile revisions unchanged");
    final tool = Tool.shaped(1, 0, CutterProfile.flat(0.001, 0.01));
    final sweep = WireSweep(Vec3(-0.001, 0.003, -0.001),
      Vec3(0.011, 0.003, -0.001),
      Vec3(-0.001, 0.003, 0.011),
      Vec3(0.011, 0.003, 0.011),
      0.00025);
    final pending = [CutMove(tool, Wire(sweep), Cut, 0, Provenance.cam(0))];
    // Include a repeated, differently sized sweep, so the adapter must send
    // every pending slab and retain its individual radius.
    pending.push(CutMove(tool,
      Wire(WireSweep(sweep.startA, sweep.startB, sweep.endA, sweep.endB, 0.0003)),
      Cut,
      1,
      Provenance.cam(1)));
    final predicted = stock.segmentExposure(a, b, 0.0001, 100000, pending);
    Assert.check(stock.volume() == before && stock.history.length == 0,
      "Pending exposure does not cut or append history");
    Assert.check(revisions.join(",") == stock.tileRevisions().join(","),
      "Pending exposure leaves revisions unchanged");
    var refusedPending = false;
    try stock.segmentExposure(a, b, 0, 1, pending) catch (_:StockExposureLimit) refusedPending = true;
    Assert.check(refusedPending, "Pending array length obeys the work budget with a typed limit");
    refusedPending = false;
    try stock.segmentExposure(a, b, 0, 2, pending) catch (_:StockExposureLimit) refusedPending = true;
    Assert.check(refusedPending, "Native pending preparation returns the same typed resource limit");
    refusedPending = false;
    try stock.segmentExposure(a, b, 0, 100000,
      [CutMove(tool, Path(Line(a, b)), Cut, 0, Provenance.cam(0))]) catch (_:Exception) refusedPending = true;
    Assert.check(refusedPending, "Pending exposure rejects nonwire paths");
    Assert.check(stock.volume() == before && stock.history.length == 0, "Refused pending exposure preserves stock");
    stock.cut(pending);
    final applied = stock.segmentExposure(a, b, 0.0001);
    Assert.check(applied.intervals.length == predicted.intervals.length,
      "Pending and applied exposure partition equally");
    for (i in 0...applied.intervals.length) {
      Assert.check(applied.intervals[i].from == predicted.intervals[i].from
        && applied.intervals[i].to == predicted.intervals[i].to,
        "Pending and applied contact fractions are bit-identical");
    }
    contact = stock.segmentExposure(a, b);
    Assert.check(contact.intervals.length == 2, "A sub-grid kerf divides exposure into remaining pieces");
    // Compare with the stored depths independently of the swept geometry.
    Assert.near(contact.coveredLength, 0.0094, "Exposure omits already removed material");
    final grid = stock.lattice.grid(Y);
    final i = Math.round((a.x - grid.originU) / grid.spacing);
    final j = Math.round((a.z - grid.originV) / grid.spacing);
    var measured = 0.0;
    for (span in stock.ray(i, j, Y)) measured += span.hi - span.lo;
    Assert.near(contact.coveredLength, measured, "Exposure preserves actual stored material depths", 1e-14);
    final near = stock.segmentExposure(a, b, 0.0001);
    Assert.near(near.coveredLength, 0.0098,
      "A thermal influence radius includes rounded material ends and kerf faces");
    final reversed = stock.segmentExposure(b, a);
    Assert.near(reversed.coveredLength, contact.coveredLength, "Reversing a wire preserves contact length");
    Assert.near(reversed.intervals[0].to, 1 - contact.intervals[1].from,
      "Reversed intervals retain their axial identity");
    var refused = false;
    try stock.segmentExposure(a, b, 0, 1) catch (_:Exception) refused = true;
    Assert.check(refused, "Exhausted exposure work refuses");
    refused = false;
    try stock.segmentExposure(a, a) catch (_:Exception) refused = true;
    Assert.check(refused, "Zero-length exposure refuses");
    println("Stock axial exposure: remaining material, influence radius, read-only state and budgets passed");
  }
}
