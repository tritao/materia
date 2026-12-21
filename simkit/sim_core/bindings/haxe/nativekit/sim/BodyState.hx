package nativekit.sim;

import NativeKitScene;
import NativeKitSim;
import spatialkit.Transform3;

/** Immutable copy of one simulated body's state. */
class BodyState {
  public final body:nksim_body;
  public final node:nkscene_node_id;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final pose:Transform3;
  public final linearVelocityX:Float;
  public final linearVelocityY:Float;
  public final linearVelocityZ:Float;
  public final angularVelocityX:Float;
  public final angularVelocityY:Float;
  public final angularVelocityZ:Float;
  public final sleeping:Bool;

  private function new(value:nksim_body_state) {
    body = value.get_body();
    node = value.get_node();
    x = value.get_position(0);
    y = value.get_position(1);
    z = value.get_position(2);
    pose = new Transform3(x,
      y,
      z,
      value.get_rotation(0),
      value.get_rotation(1),
      value.get_rotation(2),
      value.get_rotation(3));
    linearVelocityX = value.get_linear_velocity(0);
    linearVelocityY = value.get_linear_velocity(1);
    linearVelocityZ = value.get_linear_velocity(2);
    angularVelocityX = value.get_angular_velocity(0);
    angularVelocityY = value.get_angular_velocity(1);
    angularVelocityZ = value.get_angular_velocity(2);
    sleeping = value.get_sleeping() != 0;
  }

  @:allow(nativekit.sim.SimWorld,
    nativekit.sim.SimSnapshot, nativekit.sim.SimFrame,
    nativekit.sim.Body) static function fromNative(value:nksim_body_state):BodyState return new BodyState(value);
}
