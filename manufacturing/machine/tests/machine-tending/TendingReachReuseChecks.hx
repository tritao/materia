import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.motion.planner.PlannerSpace;
import materia.motion.planner.SavedPathValidation;
import materia.motion.robot.JointMotionPolicy.JointMotionRates;
import materia.motion.robot.JointPathTiming;

/** Independent analytic wall with a gap; endpoints alone cannot certify a crossing. */
private class ReuseWall implements PlannerSpace {
  public var pointQueries = 0;
  public var edgeQueries = 0;
  public function new() {}
  public function dimension():Int return 2;
  public function lower():Array<Float> return [-1.0, -1.0];
  public function upper():Array<Float> return [1.0, 1.0];
  public function invalid(q:Array<Float>):Null<String> {
    pointQueries++;
    return Math.abs(q[0]) <= 0.05 && Math.abs(q[1]) >= 0.15 ? "wall" : null;
  }
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    edgeQueries += count;
    return [for (i in 0...count) {
      final x = edges[4 * i];
      final y = edges[4 * i + 1];
      final dx = edges[4 * i + 2] - x;
      final dy = edges[4 * i + 3] - y;
      var clear = true;
      if (dx == 0) {
        clear = Math.abs(x) > 0.05 || (Math.abs(y) < 0.15 && Math.abs(y + dy) < 0.15);
      }
      else {
        final a = (-0.05 - x) / dx;
        final b = (0.05 - x) / dx;
        final enter = Math.max(0, Math.min(a, b));
        final exit = Math.min(1, Math.max(a, b));
        if (enter <= exit) clear = Math.abs(y + dy * enter) < 0.15 && Math.abs(y + dy * exit) < 0.15;
      }
      clear;
    }];
  }
}

class TendingReachReuseChecks {
  static var assertions = 0;
  static function require(value:Bool, reason:String):Void {
    assertions++;
    if (!value) throw reason;
  }
  static function saved():TendingReach.TendingReachResult return TendingReachLayout.decode(TendingReachCertificate.JSON)
    .result;

  public static function run():Void {
    final wall = ReuseWall();
    final from = [-0.8, 0.6];
    final to = [0.8, 0.5];
    final timing =
      JointPathTiming([for (_ in 0...2) JointMotionRates(velocity: 1.0, acceleration: 2.0, jerk: 8.0)]);
    final path = [from, [-0.1, 0.0], [0.1, 0.0], to];
    final before = materia.project.CanonicalJson.write(path);
    final good = TendingReachReuse.route(wall, path, from, to, timing);
    require(good.reused && good.positions != null, "valid route is retained");
    require(wall.pointQueries == 4 && wall.edgeQueries == 3, "retained route is checked without invoking path search");
    require(materia.project.CanonicalJson.write(good.positions) == before
      && materia.project.CanonicalJson.write(path) == before,
      "reuse preserves the path and caller data");
    final crossing = [from, to];
    require(SavedPathValidation.failure(wall, crossing, from, to) != null,
      "clear endpoints do not hide an interior collision");
    final repaired = TendingReachReuse.route(wall, crossing, from, to, timing);
    require(!repaired.reused && repaired.positions != null, "only the invalid route is replanned");
    require(SavedPathValidation.failure(wall, repaired.positions, from, to) == null,
      "replacement crosses through the independently defined gap");
    require(crossing.length == 2, "repair does not rewrite the caller's proposal");
    final absent = TendingReachReuse.route(wall, null, from, to, timing);
    require(!absent.reused && absent.positions != null, "a missing route is planned");
    final f = materia.assembly.AssemblyFrames.identity();
    final baseMalformed = f;
    final malformed:AssemblyFrame = AssemblyFrame(baseMalformed.x, baseMalformed.y,
      baseMalformed.z, baseMalformed.qx, baseMalformed.qy, baseMalformed.qz, 2);
    require(!TendingReachReuse.sameFrame(f, malformed), "malformed quaternion is refused");
    final baseOpposite = f;
    final opposite:AssemblyFrame = AssemblyFrame(baseOpposite.x, baseOpposite.y,
      baseOpposite.z, baseOpposite.qx, baseOpposite.qy, baseOpposite.qz, -1);
    require(TendingReachReuse.sameFrame(f, opposite), "quaternion sign does not change the target rotation");

    var changed = saved();
    final firstTray = changed.trays[0];
    changed.trays[0] = {
      id: firstTray.id,
      frame: firstTray.frame,
      slots: firstTray.slots,
      pitchX: firstTray.pitchX,
      pitchY: firstTray.pitchY,
      width: firstTray.width + 1,
      depth: firstTray.depth
    };
    refused(changed, "layout, fixtures");
    changed = saved();
    changed.poses[0].position[0] += 0.1;
    refused(changed, "forward kinematics changed");
    changed = saved();
    changed.poses[0] = changed.poses[1];
    refused(changed, "missing or duplicate pose");
    changed = saved();
    final count = changed.transfers.length;
    final removed:TendingReach.TendingReachTransfer = changed.transfers.shift()
      ?? throw Exception("Missing transfer to remove");
    final repairedCell = TendingReach.revalidate(EnclosedBenchMill(), TendingCyclePlan.bearingBlocks(), changed);
    require(repairedCell.transfers.length == count
      && TendingReachReuse.findRoute(repairedCell, removed.request) != null,
      "the real cell repairs its missing route");
    for (retained in changed.transfers) {
      require(materia.project.CanonicalJson.write(TendingReachReuse.findRoute(repairedCell,
        retained.request)) == materia.project.CanonicalJson.write(retained.positions),
        "repair retains every unaffected real-cell route exactly");
    }
    require(changed.transfers.length == count - 1, "real-cell repair leaves its input certificate untouched");
    println('Tending reuse checks passed ($assertions assertions)');
  }
  static function refused(proposal:TendingReach.TendingReachResult, reason:String):Void {
    var caught = false;
    try TendingReach.revalidate(EnclosedBenchMill(),
      TendingCyclePlan.bearingBlocks(), proposal) catch (error:Exception) {
      final message = '$error';
      if (!message.contains("Saved reach cannot be reused:") || !message.contains(reason)) throw error;
      caught = true;
    }
    require(caught, 'invalid saved data must be refused: $reason');
  }
}
