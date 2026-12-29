import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockLattice;
import materia.stock.WireSweep;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.Tool;

class StockMassPropertiesTests {
  public static function run():Void {
    final stock = Stock.box(StockLattice.covering(-0.01, -0.02, -0.03, 0.01, 0.02, 0.03, 0.002),
      -0.01,
      -0.02,
      -0.03,
      0.01,
      0.02,
      0.03);
    {
      defer stock.dispose();
      final revisions = stock.tileRevisions().join(",");
      final volume = stock.volume();
      final history = stock.history.length;
      final props = stock.massProperties(20);
      final mass = 20 * 0.02 * 0.04 * 0.06;
      Assert.near(props.mass, mass, "SI density produces kilograms of remaining foam", 1e-15);
      Assert.near(props.volume, volume, "Inertia uses the same represented volume as stock", 1e-16);
      Assert.near(props.center.x, 0, "Symmetric stock centroid X", 1e-15);
      Assert.near(props.center.y, 0, "Symmetric stock centroid Y", 1e-15);
      Assert.near(props.center.z, 0, "Symmetric stock centroid Z", 1e-15);
      Assert.near(props.inertia[0], mass * (0.04 * 0.04 + 0.06 * 0.06) / 12,
        "SI Ixx includes finite transverse cells", 1e-18);
      Assert.near(props.inertia[4], mass * (0.02 * 0.02 + 0.06 * 0.06) / 12, "SI Iyy", 1e-18);
      Assert.near(props.inertia[8], mass * (0.02 * 0.02 + 0.04 * 0.04) / 12, "SI Izz", 1e-18);
      Assert.check(stock.volume() == volume && stock.history.length == history
        && stock.tileRevisions().join(",") == revisions,
        "Inertial queries preserve material, history and revisions");
      for (density in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
        var refused = false;
        try stock.massProperties(density) catch (_:Exception) refused = true;
        Assert.check(refused, "Nonpositive or nonfinite density refuses");
      }
      final sweep = WireSweep(Vec3(-0.02, -0.03, 0),
        Vec3(-0.02, 0.03, 0),
        Vec3(0.02, -0.03, 0),
        Vec3(0.02, 0.03, 0),
        0.001);
      stock.cut([CutMove(Tool(0, 0, 0.001), Wire(sweep), Cut, 0, Provenance.cam(0))]);
      final cut = stock.massProperties(20);
      final pieces = stock.components();
      Assert.check(pieces.length == 2, "Mass fixture separates into two actual pieces");
      Assert.near(cut.mass, 20 * 0.02 * 0.04 * 0.058, "Removed kerf has no inertial mass", 1e-15);
      stock.retainPoint(Vec3(0, 0, 0.015));
      final retained = stock.massProperties(20);
      Assert.near(retained.mass, cut.mass / 2, "A retained component gets only its represented mass", 1e-15);
      Assert.near(retained.center.z, 0.0155, "A retained component carries its actual centroid", 1e-15);
      Assert.near(retained.inertia[0], retained.mass * (0.04 * 0.04 + 0.029 * 0.029) / 12,
        "Offcut inertia comes from its remaining shape", 1e-18);
    }
    final empty = Stock.empty(StockLattice({
      originX: 0,
      originY: 0,
      originZ: 0,
      spacing: 0.001,
      countX: 2,
      countY: 2,
      countZ: 2
    }));
    final props = empty.massProperties(20);
    empty.dispose();
    Assert.check(props.mass == 0 && props.volume == 0, "Empty represented material cannot invent dynamic mass");
    Assert.check(props.inertia.join(",") == "0,0,0,0,0,0,0,0,0", "Empty inertia is explicit");
    println("Stock mass properties: represented material, SI inertia, retained pieces and read-only queries passed");
  }
}
