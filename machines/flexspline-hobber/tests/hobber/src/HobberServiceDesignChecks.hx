import hobber.HobberDrives;
import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.design.DesignRequirement;
import materia.machine.motion.BallNut;

/** Physical service datums and long-tool access, independent of the removal
 * sweep. The nut may reverse, but the existing carriage interface must stay. */
class HobberServiceDesignChecks {
  public static function run(machine:FlexsplineHobber):Array<String> {
    final drive = HobberDrives.x(HobberSkeleton.reference());
    final nut = BallNut();
    final block = HobberDrives.nutBlock(drive, nut);
    final at = HobberDrives.poses(drive).get("nut");
    if (at == null) throw "Missing X nut pose";
    final direction = F.transformVector(at, 0, 0, 1);
    final flange = F.transformPoint(at, 0, 0, nut.bodyLength);
    final b = hobber.HobberChipCover.nutBounds(HobberSkeleton.reference());
    final expected = HobberSkeleton.reference().nutBlockFront;
    if (direction.x < 0.9999
      || Math.abs(flange.x - b.maxX) > 1e-7) {
      throw "X nut flange is not on the motor-side block face";
    }
    if (Math.abs(b.minX - expected) > 1e-7
      || Math.abs(b.maxX - expected - block.thickness) > 1e-7) {
      throw "X nut reversal displaced the carriage interface";
    }
    final poses = machine.solvedPoses();
    final back = F.inverse(HobberSkeleton.reference().workFrame());
    final members = machine.components();
    final screw = cast(members.filter(m -> m.id == "Xscrew")[0].component, materia.machine.motion.HzMotionDrawingScrew);
    final initial = machine.travel.filter(t -> t.id == "X")[0].initial;
    var reserve = 1e9;
    var barrel = 1e9;
    for (x in [HobberSkeleton.reference().xMin - 5, HobberSkeleton.reference().xRetract + 5]) {
      final delta = F.transformVector(HobberSkeleton.reference().workFrame(), x - initial, 0, 0);
      final xScrewPose = poses.get("Xscrew");
      final xNutPose = poses.get("Xnut");
      if (xScrewPose == null || xNutPose == null) throw "Missing X drive pose";
      final p = F.compose(F.inverse(xScrewPose),
        F.compose(F.translation(delta.x, delta.y, delta.z), xNutPose));
      final a = F.transformPoint(p, 0, 0, 0).z;
      final c = F.transformPoint(p, 0, 0, nut.bodyLength).z;
      final d = F.transformPoint(p, 0, 0, nut.bodyLength + nut.flangeThickness).z;
      barrel = Math.min(barrel,
        Math.min(Math.min(a, c) - screw.fixedEnd, screw.totalLength - screw.floatingEnd - Math.max(a, c)));
      reserve = Math.min(reserve,
        Math.min(Math.min(a, d) - screw.fixedEnd, screw.totalLength - screw.floatingEnd - Math.max(a, d)));
    }
    if (reserve < 10) throw "X nut loses its 10 mm race reserve at overtravel";
    final derivation = machine.derivedFasteners();
    if (derivation == null) throw "missing joint-derived X flange fasteners";
    final cache = PosedParts();
    var count = 0;
    var reach = 0.0;
    for (j in derivation.joints) {
      if (j.clampedMember == "Xnut"
        && j.receivingMember == "XnutBlock") {
        for (v in j.volumes) {
          if (v.access) {
            for (h in j.worldHoles) {
              final p = F.transformPoint(back, h.x, h.y, h.z);
              final start = p.x - v.to;
              final length = HobberSkeleton.reference().xNominal().bedRear + 5 - start;
              final tool =
                materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderAlong(Vector(start, p.y, p.z),
                Vector.X(), v.diameter / 2, 0, length));
              final box = PosedParts.boxOf(tool);
              for (m in members) {
                if ((switch m.id {
                  case "Xmotor" | "Xmotor-shaft" | "Xfixed" | "XfloatingRing": false;
                  default: true;
                })) {
                  final memberPose = poses.get(m.id);
                  if (memberPose == null) throw "Missing pose for " + m.id;
                  final pose = F.compose(back, memberPose);
                  final other = cache.box(m.component, pose);
                  if (PosedParts.apart(box, other, 0)) continue;
                  final part = cache.posed(m.component, pose);
                  final volume = part.intersectionVolume(tool);
                  part.close();
                  if (volume > 1e-3) throw 'X flange long driver meets ${m.id}: $volume mm3';
                }
              }
              reach = Math.max(reach, length);
              tool.close();
              count++;
            }
          }
        }
      }
    }
    var moduleMass = 0.0;
    var stroke = 0.0;
    var endClear = 0.0;
    for (r in machine.serviceRemovals()) {
      switch r {
        case ServiceRemoval("erobWithSaddle", group, _, _, _): moduleMass = HobberJointLoads.massOf(machine, group);
        case ServiceRemoval("xScrewWithdrawal", _, steps, _, _):
          stroke = steps[0].distance;
          final xScrewPose = poses.get("Xscrew");
          if (xScrewPose == null) throw "Missing Xscrew pose";
          final bounds = cache.box(screw, F.compose(back, xScrewPose));
          endClear = bounds.minX + stroke - HobberSkeleton.reference().xNominal().bedRear;
        default:
      }
    }
    if (endClear < HobberServiceAccess.SERVICE_CLEARANCE - 1e-7)
      throw "X screw stroke does not clear the rear of the bed";
    cache.close();
    if (count == 0) throw "no X flange driver axes checked";
    return [
      'X service: motor-side flange at X${flange.x}; block datum ${b.minX}..${b.maxX} retained. Whole-nut race reserve $reserve mm, barrel reserve $barrel mm at 5 mm overtravel.',
      'X flange access: $count joint-derived long-driver corridors clear to bed rear +5; maximum reach ${Math.ceil(reach)} mm. Motor, BK12 and BF ring removed; chip guards retained.',
      'Service module: Z saddle, eRob and head ${moduleMass.roundTo(2)} kg with Y servo off; X withdrawal $stroke mm, screw-tip clearance past bed $endClear mm.'
    ];
  }
}
