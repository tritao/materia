import StockKitNative;
import spatialkit.Vec3;
import stockkit.CutMove;
import stockkit.Stock;
import stockkit.StockLattice;
import stockkit.WireSweep;
import toolpathkit.path.Provenance;
import toolpathkit.tool.Tool;

class StockMaterialBoxesTests {
  public static function run():Void {
    Assert.check(StockKitNative.sk_api_version() == StockKitNativeConstants.SK_API_VERSION,
      "Native material enclosure contract matches the generated API version");
    var stock = Stock.box(StockLattice.covering(-0.01, -0.02, -0.03, 0.01, 0.02, 0.03, 0.002),
      -0.01,
      -0.02,
      -0.03,
      0.01,
      0.02,
      0.03);
    try {
      var revisions = stock.tileRevisions().join(","), volume = stock.volume();
      var shape = stock.materialBoxes();
      Assert.check(shape.boxes.length == 1 && shape.axialMargin == 0,
        "Exact rectangular stock coalesces to one collision solid");
      Assert.near(shape.boxes[0].min.x, -0.01, "Collision shape retains centred stock X frame", 1e-15);
      Assert.near(shape.boxes[0].max.y, 0.02, "Collision shape retains actual column footprint", 1e-15);
      Assert.near(shape.boxes[0].min.z, -0.03, "Collision shape retains exact material depth", 1e-15);
      Assert.near(shape.gridMargin, 0.002 / Math.sqrt(2), "Collision model reports transverse lattice uncertainty",
        1e-15);
      Assert.check(shape.work > 0 && stock.tileRevisions().join(",") == revisions && stock.volume() == volume,
        "Collision decomposition is read-only and reports work");
      var sweep = new WireSweep(new Vec3(-0.02, -0.03, 0),
        new Vec3(-0.02, 0.03, 0),
        new Vec3(0.02, -0.03, 0),
        new Vec3(0.02, 0.03, 0),
        0.00001);
      stock.cut([new CutMove(new Tool(0, 0, 0.001), Wire(sweep), Cut, 0, Provenance.cam(0))]);
      var before = stock.massProperties(20);
      shape = stock.materialBoxes(0.01);
      Assert.check(shape.boxes.length == 2,
        "A narrow cut remains two collision solids at much larger compression tolerance");
      Assert.near(shape.boxes[1].min.z - shape.boxes[0].max.z, 0.00002, "A 20 micrometre kerf stays exact", 1e-15);
      Assert.check(shape.axialMargin <= 0.01, "Reported enclosure stays within the requested bound");
      Assert.check(stock.massProperties(20).mass == before.mass, "Envelope enlargement cannot create inertial mass");
      for (limits in [[1, 1000000], [1024, 1]]) {
        var refused = false;
        try stock.materialBoxes(0.01, limits[0], limits[1]) catch (_:Exception) refused = true;
        Assert.check(refused, "Collision work and solid-count limits refuse excessive output");
      }
      var refused = false;
      try stock.materialBoxes(-1) catch (_:Exception) refused = true;
      Assert.check(refused, "Negative collision expansion refuses");
      var tilted = Stock.box(stock.lattice, -0.01, -0.02, -0.03, 0.01, 0.02, 0.03);
      try {
        var moving = new WireSweep(new Vec3(-0.02, -0.03, -0.000002),
          new Vec3(-0.02, 0.03, 0),
          new Vec3(0.02, -0.03, 0),
          new Vec3(0.02, 0.03, 0.000002),
          0.00001);
        tilted.cut([new CutMove(new Tool(0, 0, 0.001), Wire(moving), Cut, 0, Provenance.cam(0))]);
        var packed = tilted.materialBoxes(0.01), intervals = tilted.ray(1, 1);
        Assert.check(packed.boxes.length == 2 && intervals.length == 2,
          "A varying sub-grid gap compresses to two solids within its own clearance budget");
        Assert.check(packed.axialMargin > 0 && packed.axialMargin <= 0.000005,
          "Narrow-gap growth respects a quarter of the original gap");
        Assert.check(packed.boxes[1].min.z - packed.boxes[0].max.z >= (intervals[1].lo - intervals[0].hi) / 2,
          "The compressed varying gap retains at least half its original clearance");
      } catch (error:Exception) {
        tilted.dispose();
        throw error;
      }
      tilted.dispose();
    } catch (error:Exception) {
      stock.dispose();
      throw error;
    }
    stock.dispose();
    println("Stock material boxes: bounded column enclosure, reserved narrow gaps and read-only geometry passed");
  }
}
