import hobber.*;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.modeling.AssemblyModel;
import machinekit.assembly.PosedParts;

/** Rectangular sheet against existing machine at travel endpoints; no fabricated backing/strength claim. */
class HobberTrayClearanceStudy {
  public static function main():Void {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/machines/flexspline-hobber/studies/data/tray-mounting-proposal.json").isOk())
      {
      var parent = ({var _p = std.fs.Path.of(root).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == root || parent.length == 0) throw "Cannot find tray proposal";
      root = parent;
    }
    var folder = root + "/machines/flexspline-hobber",
      p:Dynamic = cadkit.parametric.DocumentCodec
        .parseJson(std.fs.Files.readText(folder + "/studies/data/tray-mounting-proposal.json").unwrap());
    var blankMm:Null<Array<Float>> = p.tray.blankMm, openingBoundsMm:Null<Array<Float>> = p.tray.openingBoundsMm;
    var blank = blankMm ?? throw "Tray proposal has no blank size",
      opening = openingBoundsMm ?? throw "Tray proposal has no opening bounds";
    var z = hobber.HobberSkeleton.reference().foundationDimensions("bed")[2];
    var raw = Part.box(blank[0], blank[1], blank[2]),
      sheet = raw.translated(new Vector(0,
        0,
        z + p.stackZMm.trayUnderside));
    raw.close();
    var tool = Part.prism([
      new Vector(opening[0], opening[1]),
      new Vector(opening[2], opening[1]),
      new Vector(opening[2], opening[3]),
      new Vector(opening[0], opening[3])
    ],
      z + p.stackZMm.trayUnderside - 1,
      z + p.stackZMm.trayTop + 1);
    var ring = machinekit.component.Solids.cut(sheet, [tool]);
    var machine = new FlexsplineHobber(), model = new AssemblyModel("mm");
    machine.addTo(model, "");
    var state = model.initialState();
    var posed = PosedParts.moved(ring, state.worldPose("bed/casting"));
    ring.close();
    var box = PosedParts.boxOf(posed),
      cache = new PosedParts(),
      samples = 0,
      exact = 0,
      verified:Map<String, Bool> = [];
    var conflicts:Array<Dynamic> = [];
    {
      defer {
        cache.close();
        posed.close();
      }
      var ranges = [for (t in machine.travel)[t.lower, t.upper]];
      for (x in ranges[0]) for (y in ranges[1]) for (zPos in ranges[2]) for (a in [-Math.PI / 12, 0.0, Math.PI / 12])
        {
        state.setJoint("X", x);
        state.setJoint(FlexsplineHobber.Y, y);
        state.setJoint("Z", zPos);
        state.setJoint(FlexsplineHobber.A, a);
        state.forwardKinematics();
        for (row in machine.components()) if (!HobberEnclosureFit.external(row.id)) {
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
        samples++;
      }
    }
    std.fs.Files.writeText(folder + "/studies/data/tray-clearance-screen.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        revision: p.revision,
        samples: samples,
        exactPairs: exact,
        conflicts: conflicts,
        scope: "Rectangular sheet vs existing machine at X/Y/Z endpoints and three A positions. No continuous sweep, gasket, frame, supports or sleeve/anchor assembly acceptance."
      }),
      "  ")).unwrap();
    if (conflicts.length > 0) throw "Rectangular tray clashes: " + materia.project.CanonicalJson.write(conflicts);
    println('Rectangular tray clears machine in $samples sampled states, $exact unique exact pairs.');
  }
}
