import materia.cam.HobbingJob;
import materia.cam.HobbingLimits;
import materia.cam.HobbingSettings;
import materia.spatial.Vec3;

/** HB8 adapter: CAM dimensions/limits come from the assembled HB6 reference machine. */
class FlexsplineHobberCam {
  public static function job(machine:FlexsplineHobber, ?settings:HobbingSettings):HobbingJob {
    final x = machine.travel.filter(t -> t.id == "X")[0];
    final y = machine.travel.filter(t -> t.id == "Y")[0];
    final z = machine.travel.filter(t -> t.id == "Z")[0];
    // A's actual installed joint range, rather than the swivel recipe's generic maximum.
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    final tilt = model.definition("hobber").joints.filter(j -> j.id == FlexsplineHobber.A)[0].limits;
    if (tilt.lower == null || tilt.upper == null) throw "Hobber needs installed swivel limits";
    final low = tilt.lower;
    final high = tilt.upper;
    if (low == null || high == null) throw "Hobber needs installed swivel limits";
    final limits = HobbingLimits(Vec3(x.lower, y.lower, z.lower),
      Vec3(x.upper, y.upper, z.upper),
      low,
      high,
      machine.spindle.maxSpeed() * 60 / (2 * Math.PI),
      machine.tableSpec.maxSpeed * 60 / (2 * Math.PI));
    return HobbingJob(machine.spec, machine.hob.design, machine.hob.parameterNumber("height"), settings,
      limits);
  }
}
