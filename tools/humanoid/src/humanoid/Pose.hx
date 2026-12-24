package humanoid;

import materia.project.FileAccess;
import materia.project.JsonText;
import robotkit.model.RobotModel;

/** A named pose from robotkit_mjcf_import's poses.json: an MJCF keyframe. */
class Pose {
  public final name:String;
  public final rootPosition:Array<Float>;
  public final rootRotation:Array<Float>;
  final joints:Map<String, Float>;
  final actuatorTargets:Map<String, Float>;

  public function new(name:String,
      rootPosition:Array<Float>,
      rootRotation:Array<Float>,
      joints:Map<String, Float>,
      actuatorTargets:Map<String, Float>) {
    this.name = name;
    this.rootPosition = rootPosition;
    this.rootRotation = rootRotation;
    this.joints = joints;
    this.actuatorTargets = actuatorTargets;
  }

  /** Joint positions in model joint order; joints the pose omits stay at zero. */
  public function jointPositions(model:RobotModel):Array<Float> return [for (joint in model.joints)
    joints.exists(joint.id) ? joints.get(joint.id) : 0.0];

  /** The pose's control for an actuator: a position servo's target. */
  public function actuatorTarget(actuatorId:String):Float return actuatorTargets.exists(actuatorId)
    ? actuatorTargets.get(actuatorId) : 0.0;

  public static function load(path:String, name:String):Pose {
    var root = JsonText.parse(FileAccess.readText(path), path).asObject();
    var poses = root == null ? null : root.array("poses");
    if (poses == null) throw 'no poses array in $path';
    for (rawPose in poses) {
      var pose = rawPose.asObject();
      if (pose == null || pose.string("name") != name) continue;
      return new Pose(name,
        floats(pose.field("rootPosition")),
        floats(pose.field("rootRotation")),
        values(pose.field("joints")),
        values(pose.field("actuatorTargets")));
    }
    throw 'no pose $name in $path';
  }

  static function floats(value:Null<std.json.JsonValue>):Array<Float> {
    var items = value == null ? null : value.asList();
    if (items == null) return [];
    return [for (item in items) {
      var n = item.asNumber();
      if (n == null) throw "expected number in pose";
      n;
    }];
  }

  static function values(value:Null<std.json.JsonValue>):Map<String, Float> {
    var result = new Map<String, Float>();
    var obj = value == null ? null : value.asObject();
    if (obj != null) for (entry in obj) {
      var n = entry.value.asNumber();
      if (n == null) throw 'expected number for ${entry.name}';
      result.set(entry.name, n);
    }
    return result;
  }
}
