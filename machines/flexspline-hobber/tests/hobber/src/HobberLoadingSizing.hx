import hobber.HobberDrives;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.gear.GearSpec;
import materia.gear.Involute;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;

/** The retract one loading direction needs, and the head part that sets it. */
typedef LoadingDirection = {
  direction:String,
  minimumClearRetractMm:Float,
  roundedRetractMm:Float,
  limitingPart:String,
  exactCommonChecks:Int
};

/** The loading retracts of one gear size and the assumptions they were measured under. */
typedef LoadingMeasurement = {
  outsideMm:Float,
  faceMm:Float,
  headZMm:Float,
  hobShiftMm:Float,
  aDegrees:Array<Int>,
  aSampleStepDegrees:Float,
  angularRadiusBoundMm:Float,
  angularPaddingMm:Float,
  headClearanceMm:Float,
  frontLiftMm:Float,
  frontApproachMm:Float,
  results:Array<LoadingDirection>
};

/** Geometry-derived, conservative loading corridors. mm, work radial X towards column.
    The robot is on -X. Y parks at zero; B stopped. A remains anywhere +/-15 deg.
    Angular sampling is enclosed by a displacement bound, not assumed continuous proof. */
class HobberLoadingSizing {
  public static inline final APPROACH = 250.0;
  public static inline final FRONT_LIFT = 35.0;
  public static inline final CLEARANCE = 10.0;
  static function box(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float,
      z1:Float):Part return materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(x0, x1, y0, y1, z0,
    z1));
  /** Head-clearance volumes include 10 mm clearance plus the all-angle enclosure.
      The filled cup locating volume is checked only against the X group here;
      actual hollow cup and jaw/fixture checks are separate. */
  static function corridor(radius:Float, top:Bool, pad:Float):Array<Part> {
    final z = 363.0;
    final r = radius + pad;
    if (top) {
      return [
        materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(r, z - pad, z + 120 + 40 + pad)),
        materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(radius + 25 + pad, z + 30 - pad, 1400))
      ];
    }
    final parts = [
      materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(r, z - pad, z + FRONT_LIFT + 40 + pad)),
      box(-600, 0, -r, r, z + FRONT_LIFT - pad, z + FRONT_LIFT + 40 + pad)
    ];
    // Two side fingers: rear extent +15 mm, 25 mm outside the cup,
    // 3 mm nominal contact engagement, gripping its upper 10 mm.
    for (side in [-1, 1]) {
      parts.push(box(
        -600,
        15 + pad,
        side < 0 ? -radius - 25 - pad : radius - 3 - pad,
        side < 0 ? -radius + 3 + pad : radius + 25 + pad,
        z + 30 - pad,
        z + FRONT_LIFT + 55 + pad));
    }
    // Wrist/palm is entirely in front, away from the column.
    parts.push(box(
      -600,
      -radius - 25 + pad,
      -radius - 25 - pad,
      radius + 25 + pad,
      z + 40 - pad,
      z + FRONT_LIFT + 80 + pad));
    return parts;
  }
  static function group(machine:FlexsplineHobber, axis:String):Map<String, Bool> {
    final def = machine.definition();
    final ids:Map<String, Bool> = [];
    ids.set(def.joints.filter(j -> j.id == HobberDrives.jointId(axis))[0].child, true);
    var changed = true;
    while (changed) {
      changed = false;
      for (j in def.joints) {
        if (ids.exists(j.parent) && !ids.exists(j.child)) {
          ids.set(j.child, true);
          changed = true;
        }
      }
    }
    return ids;
  }
  public static function measure(machine:FlexsplineHobber):LoadingMeasurement {
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    final state = model.initialState();
    final cache = PosedParts();
    final canonical = F.inverse(hobber.HobberSkeleton.reference().workFrame());
    state.setJoint("X", machine.travel[0].upper);
    state.setJoint(FlexsplineHobber.Y, 0);
    state.setJoint("Z", 0);
    state.setJoint(FlexsplineHobber.A, 0);
    state.forwardKinematics();
    final moving = group(machine, "X");
    final rotating = group(machine,
      FlexsplineHobber.A);
    final members = machine.components().filter(m -> moving.exists(m.id));
    var maxRadius = 0.0;
    for (m in members) {
      if (rotating.exists(m.id)) {
        final b = cache.box(m.component, F.compose(canonical, state.worldPose(m.id)));
        for (y in [b.minY, b.maxY]) {
          for (z in [b.minZ, b.maxZ]) {
            maxRadius = Math.max(maxRadius,
              Math.sqrt(y * y + (z - 363) * (z - 363)));
          }
        }
      }
    }
    final angularPad = maxRadius * Math.PI / 360;
    final poses:Array<{part:MachineComponent, id:String, pose:AssemblyFrame}> = [];
    for (deg in -15...16) {
      state.setJoint(FlexsplineHobber.A, deg * Math.PI / 180);
      state.forwardKinematics();
      for (m in members) {
        final raw = F.compose(canonical, state.worldPose(m.id));
        final p:AssemblyFrame = AssemblyFrame(raw.x - machine.travel[0].upper, raw.y, raw.z, raw.qx, raw.qy, raw.qz,
          raw.qw);
        poses.push({part: m.component, id: m.id, pose: p});
      }
    }
    final radius = machine.spec.tipRadius();
    final answers:Array<LoadingDirection> = [];
    {
      defer cache.close();
      for (top in [false, true]) {
        final volumes = corridor(radius, top, CLEARANCE + angularPad);
        var last = "";
        var calls = 0;
        function clear(x:Float):Bool {
          for (row in poses) {
            final p = F.compose(F.translation(x, 0, 0), row.pose);
            final b = cache.box(row.part, p);
            for (volume in volumes) {
              final bb = volume.shape.bounds();
              final lo = bb.get_min();
              final hi = bb.get_max();
              if (b.minX >= hi.get_x() || b.maxX <= lo.get_x() || b.minY >= hi.get_y()
                || b.maxY <= lo.get_y() || b.minZ >= hi.get_z() || b.maxZ <= lo.get_z()) {
                continue;
              }
              final solid = cache.posed(row.part, p);
              final overlap = PosedParts.sharedVolume(solid, volume);
              solid.close();
              calls++;
              if (overlap > 0.001) {
                last = row.id;
                return false;
              }
            }
          }
          return true;
        }
        var low = machine.travel[0].lower;
        var high = 250.0;
        if (!clear(high)) throw "loading corridor does not clear analysis upper bound";
        while (high - low > 0.25) {
          final middle = (low + high) / 2;
          if (clear(middle)) high = middle;
          else low = middle;
        }
        final retract = Math.ceil(high / 5) * 5;
        if (!clear(retract)) throw "rounded loading retract is obstructed";
        answers.push({
          direction: top ? "top" : "front",
          minimumClearRetractMm: high,
          roundedRetractMm: retract,
          limitingPart: last,
          exactCommonChecks: calls
        });
        for (v in volumes) v.close();
      }
    }
    return {
      outsideMm: 2 * radius,
      faceMm: machine.spec.faceWidth,
      headZMm: 0,
      hobShiftMm: 0,
      aDegrees: [-15, 15],
      aSampleStepDegrees: 1,
      angularRadiusBoundMm: maxRadius,
      angularPaddingMm: angularPad,
      headClearanceMm: CLEARANCE,
      frontLiftMm: FRONT_LIFT,
      frontApproachMm: APPROACH,
      results: answers
    };
  }
  public static function run():Void {
    final rows:Array<LoadingMeasurement> = [];
    for (spec in [
      GearSpec(0.5, 48, 20, Involute(20 * Math.PI / 180)),
      GearSpec(0.5, 278, 20, Involute(20 * Math.PI / 180))
    ]) {
      rows.push(measure(FlexsplineHobber(spec)));
    }
    var frontMax = 0.0;
    var topMax = 0.0;
    for (row in rows) {
      for (result in row.results) {
        final limit = result.direction
          == "front" ? hobber.HobberSkeleton.reference().xRetract : hobber.HobberSkeleton.reference().topRetract;
        if (result.roundedRetractMm > limit) throw "loading retract obstructs a supported size";
        if (result.direction == "front") frontMax = Math.max(frontMax, result.roundedRetractMm);
        else topMax = Math.max(topMax, result.roundedRetractMm);
      }
    }
    if (frontMax != hobber.HobberSkeleton.reference().xRetract || topMax != hobber.HobberSkeleton.reference()
      .topRetract) {
      throw "loading retract must be the geometry-derived 5 mm round-up for the largest required corridor";
    }
    println(materia.project.CanonicalJson.write({
      mechanicalFront: hobber.HobberSkeleton.reference().xNominal(),
      mechanicalTopAlternative: hobber.HobberSkeleton.reference()
        .xDimensions(hobber.HobberSkeleton.reference().topRetract),
      basis: "Assumed side-jaw gripper and front wrist; actual head solids; all A enclosed by 1-degree samples plus R*half-angle displacement padding; B stopped, Y=Z=0; exact hollow-cup and unpadded jaw/fixture paths checked separately",
      configurations: rows
    }));
  }
}
