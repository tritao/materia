package materia.machine.process.pressbrake;

import NativeKitSim;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Transform3;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;

/** The live press body that carries stock through a stroke, bound to the session that owns it. */
class PressCarrier {

  /** A press link body, such as the bed of a simulated robot assembly. */
  public function new(public final session:SimSession, final body:nksim_body) {
    if (session == null || body == null || body.rawValue == 0)
      throw SheetDiagnosis("press.carrier", "A press carrier needs its session and a live native body");
    session.bodyPose(body);
  }

  /** The body of one of the session's own objects. */
  public static function ofObject(session:SimSession, object:SimObject):PressCarrier {
    if (session == null || object == null)
      throw SheetDiagnosis("press.carrier", "A press carrier needs its session and object");
    final found = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), object.handle);
    if (found.status != 0) throw SheetDiagnosis("press.carrier", "The press carrier object has no native body");
    return PressCarrier(session, found.out_body);
  }

  /** Measured world placement in metres. */
  public function pose():Transform3 return session.bodyPose(body);

  /** Drive `object` at `offset` from this carrier on every tick. */
  public function hold(object:SimObject, offset:Transform3):Void session.holdObject(object, body, offset);
}
