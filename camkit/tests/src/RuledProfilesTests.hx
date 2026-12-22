import camkit.CamContour;
import camkit.foam.RuledProfiles;
import camkit.foam.RuledProfiles.ProfileSync;
import spatialkit.Vec3;

class RuledProfilesTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function refuses(action:Void->Void, message:String):Void {
    var caught = false;
    try action() catch (_:Exception) caught = true;
    check(caught, message);
  }

  public static function run():Int {
    checks = 0;
    var a = new CamContour([new Vec3(0, 0, 0), new Vec3(2, 0, 0), new Vec3(2, 2, 0), new Vec3(0, 2, 0)]);
    var b = new CamContour([
      new Vec3(0, 0, 1),
      new Vec3(0.5, 0, 1),
      new Vec3(1, 0, 1),
      new Vec3(1, 1, 1),
      new Vec3(0, 1, 1)
    ]);
    var paired = new RuledProfiles(a, b);
    check(paired.spans.length == 5, "extra tip vertex subdivides the root edge");
    for (span in paired.spans) {
      check(span.a0.distanceTo(new Vec3(2 * span.b0.x, 2 * span.b0.y, 0)) < 1e-12,
        "homothetic profiles remain proportional");
      check(span.a1.distanceTo(new Vec3(2 * span.b1.x, 2 * span.b1.y, 0)) < 1e-12, "span end remains proportional");
    }
    var c = new CamContour([new Vec3(0, 0, 1), new Vec3(3, 0, 1), new Vec3(3, 1, 1), new Vec3(0, 1, 1)]);
    var synced = new RuledProfiles(a, c,
      [new ProfileSync(0, 0), new ProfileSync(1, 1), new ProfileSync(2, 2), new ProfileSync(3, 3)]);
    var defaultPair = new RuledProfiles(a, c);
    check(defaultPair.spans.length == 4,
      "equal vertex counts default to vertex pairing, not global perimeter fractions");
    check(synced.spans.length == 4, "sync points preserve corresponding corners despite unequal perimeter fractions");
    for (i in 0...4) {
      check(synced.spans[i].a0.distanceTo(a.vertices[i]) < 1e-12, "root corner preserved");
      check(synced.spans[i].b0.distanceTo(c.vertices[i]) < 1e-12, "tip corner preserved");
      check(defaultPair.spans[i].b0.distanceTo(c.vertices[i]) < 1e-12,
        "default pairing preserves the intended tip corner");
      var next = synced.spans[(i + 1) % 4];
      check(synced.spans[i].a1.distanceTo(next.a0) < 1e-12 && synced.spans[i].b1.distanceTo(next.b0) < 1e-12,
        "closed continuous paired contour");
    }
    refuses(() -> {
      new RuledProfiles(a, b, []);
    }, "empty sync refused");
    refuses(() -> {
      new RuledProfiles(a, b, [new ProfileSync(0, 0), new ProfileSync(2, 2), new ProfileSync(1, 3)]);
    }, "reversed synchronization refused");
    refuses(() -> {
      new RuledProfiles(a, b, [new ProfileSync(0, 0), new ProfileSync(4, 3)]);
    }, "out-of-range synchronization refused");
    var reversed = b.vertices.copy();
    reversed.reverse();
    refuses(() -> {
      new RuledProfiles(a, new CamContour(reversed));
    }, "opposite winding refused");
    println('Ruled profile pairing tests passed ($checks assertions)');
    return checks;
  }
}
