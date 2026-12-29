import fixtures.ChainFixtures;
import fixtures.CoreComparison;
import fixtures.CoreFixtures;
import fixtures.OracleFixtures;
import fixtures.SampledReferenceFixtures;
import materia.toolpath.tool.CutterProfile;
import std.test.Shards;
import std.test.Shards.TestGroup;

class StockKitTests {
  public static function main():Void {
    // Each group is independent of the others, so that the workspace can run them as parallel shards.
    // The quick groups are native, hobbing-schedule and sampled-reference checks; the thorough ones add the HB4 reference cut and compare
    // the core with the OCCT oracle on every fixture and contour each result. `--quick` runs only the quick groups.
    final groups:Array<TestGroup> = [
      {name: "StockMaterialBoxesTests", run: StockMaterialBoxesTests.run, weight: 0.05},
      {name: "StockMassPropertiesTests", run: StockMassPropertiesTests.run, weight: 0.05},
      {name: "StockExposureTests", run: StockExposureTests.run, weight: 0.05},
      {name: "WireTests", run: WireTests.run, weight: 0.05},
      {name: "RingMetrologyTests", run: RingMetrologyTests.run, weight: 0.1},
      {name: "HobbingTests", run: HobbingTests.run, weight: 0.3},
      {name: "RingStockTests", run: RingStockTests.run, weight: 0.05},
      {name: "HobbingForceTests", run: HobbingForceTests.main, weight: 0.5},
      {name: "profiles", run: profiles, weight: 0.05},
      {name: "CutMoveTests", run: CutMoveTests.run, weight: 0.05},
      {name: "SampledReferenceFixtures", run: SampledReferenceFixtures.run, weight: 4}
    ];
    final quick = std.process.Environment.arguments().contains("--quick");
    if (!quick) {
      groups.push({name: "HobbingReference", run: HobbingTests.reference, weight: 1.8});
      groups.push({name: "CoreFixtures", run: CoreFixtures.run, weight: 4.5});
      groups.push({name: "OracleFixtures", run: OracleFixtures.run, weight: 4.3});
      for (group in ChainFixtures.groups()) groups.push(group);
    }
    final everything = Shards.run(groups);
    if (everything) {
      println('StockKit ${quick ? "quick " : ""}tests passed (${Assert.count} assertions, '
        + '${CoreComparison.raysCompared} core rays checked against references)');
    }
  }

  static function profiles():Void {
    final flat = CutterProfile.flat(0.006, 0.02);
    Assert.near(flat.height(), 0.02, "flat mill height is its flute length");
    Assert.near(flat.topRadius(), 0.003, "flat mill radius");
    Assert.near(flat.fluteLength(), 0.02, "flat mill cutting zone");

    Assert.near(flat.halfSectionArea(), 0.003 * 0.02, "flat half-section is a rectangle", 1e-18);
    Assert.near(flat.volume(), Math.PI * 0.003 * 0.003 * 0.02, "flat mill volume", 1e-18);
    final ball = CutterProfile.ball(0.006, 0.003);
    Assert.near(ball.halfSectionArea(), Math.PI * 0.003 * 0.003 / 4, "ball tip is a quarter disc", 1e-18);
    Assert.near(ball.volume(), 2 / 3 * Math.PI * Math.pow(0.003, 3), "ball tip is a hemisphere", 1e-18);
    final bull = CutterProfile.bullNose(0.006, 0.001, 0.001);
    // Pappus: a quarter disc of the corner radius at distance r - rc + 4rc/3pi.
    Assert.near(bull.volume(),
      Math.PI * 0.002 * 0.002 * 0.001 + 2 * Math.PI * (0.002 + 4 * 0.001 / (3 * Math.PI)) * Math.PI * 0.001 * 0.001 / 4,
      "bull-nose corner volume by Pappus",
      1e-18);

    final ballTip = CutterProfile.ball(0.006, 0.02).below(0.001);
    // Spherical cap of height h on a sphere of radius R: pi h^2 (3R - h) / 3.
    Assert.near(ballTip.volume(),
      Math.PI * 0.001 * 0.001 * (3 * 0.003 - 0.001) / 3,
      "ball tip clipped below its equator is a spherical cap",
      1e-18);
    Assert.near(ballTip.topRadius(),
      Math.sqrt(0.003 * 0.003 - 0.002 * 0.002),
      "clipped ball radius at the cut height",
      1e-15);
    final veeTip = CutterProfile.vee(0.006, Math.PI / 2, 0.02).below(0.002);
    Assert.near(veeTip.volume(), Math.PI * 0.002 * 0.002 * 0.002 / 3, "clipped 90 degree V-bit is a cone", 1e-18);
    Assert.near(CutterProfile.flat(0.006, 0.02).below(0.005).height(),
      0.005,
      "clipped flat mill keeps only the cut height",
      1e-15);

    final held = CutterProfile.ball(0.006, 0.015).withShank(0.006, 0.01).withHolder(0.02, 0.03);
    Assert.near(held.fluteLength(), 0.015, "shank and holder do not cut");
    Assert.near(held.height(), 0.055, "holder closes the tool");
    Assert.near(held.topRadius(), 0.01, "holder radius");
    Assert.check(held.isRadiallyMonotonic(), "stepped holder still widens upwards");

    final necked = CutterProfile.flat(0.006, 0.01).withShank(0.004, 0.01);
    Assert.check(!necked.isRadiallyMonotonic(), "a neck narrower than the flutes is detected");

    final tapered = CutterProfile.taperedBall(0.002, 5 * Math.PI / 180, 0.006, 0.04);
    final cone = tapered.segments[1];
    switch cone {
      case Line(r0, z0, r1, z1, _):
        // The cone continues the ball tangentially: its direction is
        // perpendicular to the ball radius at the tangent point.
        final dr = r1 - r0;
        final dz = z1 - z0;
        Assert.near(dr * r0 + dz * (z0 - 0.001), 0.0, "taper is tangent to the ball", 1e-15);
        Assert.near(r1, 0.003, "taper reaches the shank radius");
      case _:
        Assert.check(false, "tapered ball has a conical second segment");
    }

    var rejected = false;
    try CutterProfile([Line(0,
      0, 0.003, 0, Cutting), Line(0.003, 0.001, 0.003, 0.01, Cutting)]) catch (_:Exception) rejected = true;
    Assert.check(rejected, "a gap in the profile is rejected");
    rejected = false;
    try CutterProfile([Line(0,
      0, 0.003, 0.002, Cutting), Line(0.003, 0.002, 0.004, 0.001, Cutting)]) catch (_:Exception) rejected = true;
    Assert.check(rejected, "an overhanging profile is rejected");
  }
}
