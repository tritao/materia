package machinekit.process.pressbrake;

import NativeKitSim;
import cadkit.sheetmetal.SheetDiagnosis;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import spatialkit.Transform3;

/** The live press body that carries stock through a stroke, bound to the session that owns it. */
class PressCarrier {
  public final session:SimSession;
  final body:nksim_body;

  /** A press link body, such as the bed of a simulated robot assembly. */
  public function new(session:SimSession, body:nksim_body) {
    if (session == null || body == null || body.rawValue == 0)
      throw new SheetDiagnosis("press.carrier", "A press carrier needs its session and a live native body");
    this.session = session;
    this.body = body;
    var measured = session.bodyPose(body);
  }

  /** The body of one of the session's own objects. */
  public static function ofObject(session:SimSession, object:SimObject):PressCarrier {
    if (session == null || object == null)
      throw new SheetDiagnosis("press.carrier", "A press carrier needs its session and object");
    var found = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), object.handle);
    if (found.status != 0) throw new SheetDiagnosis("press.carrier", "The press carrier object has no native body");
    return new PressCarrier(session, found.out_body);
  }

  /** Measured world placement in metres. */
  public function pose():Transform3 return session.bodyPose(body);

  /** Drive `object` at `offset` from this carrier on every tick. */
  public function hold(object:SimObject, offset:Transform3):Void session.holdObject(object, body, offset);
}
