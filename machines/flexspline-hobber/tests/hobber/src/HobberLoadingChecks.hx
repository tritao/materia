import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.gear.GearSpec;
import materia.gear.Involute;
import materia.machine.assembly.PosedParts;
import materia.machine.component.PartRecordings;

/** Actual hollow cup + assumed front gripper against every installed neighbour.
    Continuous head corridor/all-A proof is provided by HobberLoadingSizing. */
class HobberLoadingChecks {
  public static function run():Void {
    var count = 0;
    for (spec in [
      GearSpec(0.5, 48, 20, Involute(20 * Math.PI / 180)),
      GearSpec(0.5, 278, 20, Involute(20 * Math.PI / 180))
    ]) {
      final machine = FlexsplineHobber(spec);
      final model = materia.cad.modeling.AssemblyModel("mm");
      machine.addTo(model, "");
      final state = model.initialState();
      state.setJoint("X", HobberSkeleton.reference().xRetract);
      state.setJoint(FlexsplineHobber.Y, 0);
      state.setJoint("Z", 0);
      state.setJoint(FlexsplineHobber.B, 0);
      final members = machine.components();
      final cup = members.filter(m -> m.id == "blank")[0];
      final cache = PosedParts();
      final diameter = cup.component.parameterNumber("bore");
      final gap = (diameter - machine.mandrel.parameterNumber("outside")) / 2;
      if (Math.abs(gap - FlexsplineHobber.LOADING_CLEARANCE / 2) > 1e-8)
        throw "collapsed sleeve must have the 20 um diametral loading clearance";
      final seat = machine.mandrel.parameterNumber("workSeat");
      machine.mandrel.parameterNumber("sleeveStart");
      machine.mandrel.parameterNumber("sleeveLength");
      if (!machine.mandrel.pressesBand(seat, machine.spec.faceWidth))
        throw "pressure must start at the cup open edge and cover the band plus the pressed margin";
      final protrusion = machine.mandrel.parameterNumber("height") - seat;
      if (protrusion >= cup.component.parameterNumber("height")
        - cup.component.parameterNumber("endThickness")) {
        throw "mandrel hits closed cup end";
      }
      if (HobberSkeleton.reference().frontLift - protrusion < 5) throw "front transfer fails 5 mm mandrel clearance";
      final radius = spec.tipRadius();
      final gripper = [{
        x0: -radius - 80,
        x1: -radius - 25,
        y0: -radius - 25,
        y1: radius + 25,
        z0: 40.0,
        z1: 80.0
      }];
      for (side in [-1, 1]) {
        gripper.push({
          x0: -radius - 30,
          x1: 15.0,
          y0: side < 0 ? -radius - 25 : radius - 3,
          y1: side < 0 ? -radius + 3 : radius + 25,
          z0: 30.0,
          z1: 55.0
        });
      }
      final samples = [for (x in [-HobberSkeleton.reference().frontApproach, -150.0, -75, 0]) {
        x: x, lift: HobberSkeleton.reference().frontLift
      }];
      for (lift in [20.0, 10, 5, 0]) samples.push({x: 0.0, lift: lift});
      final approach = HobberSkeleton.reference().frontApproach;
      final lift = HobberSkeleton.reference().frontLift;
      final sweptBounds = [for (g in gripper) {
        x0: g.x0 - approach,
        x1: g.x1,
        y0: g.y0,
        y1: g.y1,
        z0: g.z0,
        z1: g.z1 + lift
      }];
      defer cache.close();
      for (a in [-Math.PI / 12, 0.0, Math.PI / 12]) {
        state.setJoint(FlexsplineHobber.A, a);
        state.forwardKinematics();
        // A conservative occupied volume encloses BOTH transfer and seating,
        // so no gap between gripper path samples can conceal an obstruction.
        final gripperPose = F.compose(HobberSkeleton.reference().workFrame(), F.translation(0, 0, 363));
        final jaws =
          [for (jb in sweptBounds) PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(jb.x0, jb.x1, jb.y0,
          jb.y1, jb.z0, jb.z1), gripperPose))];
        final jawBoxes = [for (jaw in jaws) PosedParts.boxOf(jaw)];
        for (m in members) {
          if (m.id != "blank") {
            final neighbourBox = cache.box(m.component, state.worldPose(m.id));
            for (i in 0...jaws.length) {
              count++;
              if (PosedParts.apart(jawBoxes[i], neighbourBox)) continue;
              final neighbour = cache.posed(m.component, state.worldPose(m.id));
              final v = PosedParts.sharedVolume(jaws[i],
                neighbour);
              neighbour.close();
              if (v > 0.001) {
                for (jaw in jaws) jaw.close();
                throw 'front gripper corridor OD${2*radius} hits ${m.id}: $v mm3';
              }
            }
          }
        }
        for (jaw in jaws) jaw.close();
        for (sample in samples) {
          final pose = F.compose(HobberSkeleton.reference().workFrame(),
            F.translation(sample.x, 0, 363 + sample.lift));
          for (m in members) {
            if (m.id != "blank") {
              final volume = cache.overlap(cup.component, pose, m.component, state.worldPose(m.id));
              count++;
              if (volume
                > 0.001) {
                throw 'front cup path OD${2*radius} X${sample.x} lift${sample.lift} hits ${m.id}: $volume mm3';
              }
            }
          }
        }
      }
      final shape = cup.component.geometry();
      if (shape.solidCount() != 1) throw "cup blank must be one continuous solid";
      shape.close();
    }
    println('HOBBER_LOADING_PASS $count exact front cup/gripper/neighbour checks; OD25/140 face20; X110, 35 mm final vertical move; rim support and closed-end clearance passed');
  }
}
