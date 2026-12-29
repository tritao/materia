package humanoid;

import materia.project.FileAccess;
import materia.project.JsonText;
import materia.robot.model.RobotModel;

/** A named pose from robotkit_mjcf_import's poses.json: an MJCF keyframe. */
class Pose {

  public function new(public final name:String,
      public final rootPosition:Array<Float>,
      public final rootRotation:Array<Float>,
      final joints:Map<String, Float>,
      final actuatorTargets:Map<String, Float>) {}

  /** Joint positions in model joint order; joints the pose omits stay at zero. */
  public function jointPositions(model:RobotModel):Array<Float> return [for (joint in model.joints)
    joints.exists(joint.id) ? joints.get(joint.id) : 0.0];

  /** The pose's control for an actuator: a position servo's target. */
  public function actuatorTarget(actuatorId:String):Float return actuatorTargets.exists(actuatorId)
    ? actuatorTargets.get(actuatorId) : 0.0;

  public static function load(path:String, name:String):Pose {
    final root = JsonText.parse(FileAccess.readText(path), path).asObject();
    final poses = root?.array("poses");
    if (poses == null) throw 'no poses array in $path';
    for (rawPose in poses) {
      final pose = rawPose.asObject();
      if (pose == null || pose.string("name") != name) continue;
      return Pose(name,
        floats(pose.field("rootPosition")),
        floats(pose.field("rootRotation")),
        values(pose.field("joints")),
        values(pose.field("actuatorTargets")));
    }
    throw 'no pose $name in $path';
  }

  static function floats(value:Null<std.json.JsonValue>):Array<Float> {
    final items = value?.asList();
    if (items == null) return [];
    return [for (item in items) {
      final n = item.asNumber();
      if (n == null) throw "expected number in pose";
      n;
    }];
  }

  static function values(value:Null<std.json.JsonValue>):Map<String, Float> {
    final result = Map<String, Float>();
    final obj = value?.asObject();
    if (obj != null) {
      for (entry in obj) {
        final n = entry.value.asNumber();
        if (n == null) throw 'expected number for ${entry.name}';
        result.set(entry.name, n);
      }
    }
    return result;
  }
}
