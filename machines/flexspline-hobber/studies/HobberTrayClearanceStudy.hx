import materia.project.FileAccess;
import hobber.*;
import cadkit.modeling.AssemblyModel;
import machinekit.assembly.PosedParts;
import machinekit.component.PartRecordings;

/** Rectangular sheet against existing machine at travel endpoints; no fabricated backing/strength claim. */
class HobberTrayClearanceStudy {
  public static function main():Void {
    var proposal = new HobberTrayProposal(), blank = proposal.blankMm, opening = proposal.openingBoundsMm;
    var z = hobber.HobberSkeleton.reference().foundationDimensions("bed")[2];
    var machine = new FlexsplineHobber(), model = new AssemblyModel("mm");
    machine.addTo(model, "");
    var state = model.initialState();
    var posed = PartRecordings.evaluate(b -> b.placeFrame(b.subtract(b.boxBetween(-blank[0] / 2, blank[0] / 2,
      -blank[1] / 2, blank[1] / 2,
      z + proposal.trayUndersideMm, z + proposal.trayUndersideMm + blank[2]),
      b.boxBetween(opening[0], opening[2], opening[1], opening[3],
      z + proposal.trayUndersideMm - 1, z + proposal.trayTopMm + 1)),
      state.worldPose("bed/casting")));
    var box = PosedParts.boxOf(posed),
      cache = new PosedParts(),
      samples = 0,
      exact = 0,
      verified:Map<String, Bool> = [];
    var conflicts:Array<{part:String, overlapMm3:Float, X:Float, Y:Float, Z:Float, A:Float}> = [];
    {
      defer {
        cache.close();
        posed.close();
      }
      var ranges = [for (t in machine.travel) [t.lower, t.upper]];
      for (x in ranges[0]) {
        for (y in ranges[1]) {
          for (zPos in ranges[2]) {
            for (a in [-Math.PI / 12, 0.0, Math.PI / 12])
              {
              state.setJoint("X", x);
              state.setJoint(FlexsplineHobber.Y, y);
              state.setJoint("Z", zPos);
              state.setJoint(FlexsplineHobber.A, a);
              state.forwardKinematics();
              for (row in machine.components()) {
                if (!HobberEnclosureFit.external(row.id)) {
                  var pose = state.worldPose(row.id), key = row.id + materia.project.CanonicalJson.write(pose);
                  if (verified.exists(key) || PosedParts.apart(box, cache.box(row.component, pose), 0)) continue;
                  verified.set(key, true);
                  exact++;
                  var other = cache.posed(row.component, pose),
                    common = posed.intersect(other),
                    volume = common.volume();
                  common.close();
                  other.close();
                  if (volume > 0.001) conflicts.push({part: row.id, overlapMm3: volume, X: x, Y: y, Z: zPos, A: a});
                }
              }
              samples++;
            }
          }
        }
      }
    }
    FileAccess.writeText(proposal.folder + "/studies/data/tray-clearance-screen.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        revision: proposal.revision,
        samples: samples,
        exactPairs: exact,
        conflicts: conflicts,
        scope: "Rectangular sheet vs existing machine at X/Y/Z endpoints and three A positions. No continuous sweep, gasket, frame, supports or sleeve/anchor assembly acceptance."
      }),
      "  "));
    if (conflicts.length > 0) throw "Rectangular tray clashes: " + materia.project.CanonicalJson.write(conflicts);
    println('Rectangular tray clears machine in $samples sampled states, $exact unique exact pairs.');
  }
}
