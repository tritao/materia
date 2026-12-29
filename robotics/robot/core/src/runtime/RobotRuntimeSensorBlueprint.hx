package materia.robot.runtime;

import RobotKitRuntime;
import materia.robot.core.ImmutableFloatArray;

/** Frame, link, and pose mount for a compiled runtime sensor. */
typedef SensorBlueprintMount = {
  frameId:String,
  linkId:String,
  link:Int,
  position:Array<Float>,
  rotation:Array<Float>
}

/** Optional sampling, range, noise, switch-window, zone, supply, and camera parameters for a compiled sensor. */
typedef SensorBlueprintOptions = {
  ?updateRate:Float,
  ?rayCount:Int,
  ?maxRange:Float,
  ?noiseStddev:Float,
  ?noiseSeed:Int,
  ?startAngleRadians:Float,
  ?fieldOfViewRadians:Float,
  ?joint:Int,
  ?windowLower:Float,
  ?windowUpper:Float,
  ?hysteresis:Float,
  ?zoneBoxes:Array<Float>,
  ?supply:String,
  ?camera:materia.robot.model.Sensor.CameraIntrinsics
}

/** Immutable lowering of one sensor and its semantic mount. */
class RobotRuntimeSensorBlueprint {
  public final frameId:String;
  public final linkId:String;
  public final link:Int;
  public final mount:materia.robot.core.SensorMount;
  public final position:ImmutableFloatArray;
  public final rotation:ImmutableFloatArray;
  public final updateRate:Float;
  public final rayCount:Int;
  public final maxRange:Float;
  public final noiseStddev:Float;
  public final noiseSeed:Int;
  public final startAngleRadians:Float;
  public final fieldOfViewRadians:Float;
  public final joint:Int;
  public final windowLower:Float;
  public final windowUpper:Float;
  public final hysteresis:Float;
  /** A `zone_input`'s boxes about its mount, six numbers each (centre, half extents) in metres, or null. */
  public final zoneBoxes:Null<ImmutableFloatArray>;
  /** A `pressure_input`'s fluid supply occurrence; it switches on at `windowLower` Pa with `hysteresis`. */
  public final supply:Null<String>;
  /** A `camera`'s nominal intrinsics, when its model declares them; it looks along its mount's +X with +Z up. */
  public final camera:Null<materia.robot.model.Sensor.CameraIntrinsics>;

  public function new(public final id:String,
      public final kind:String,
      mountSpec:SensorBlueprintMount,
      ?options:SensorBlueprintOptions) {
    frameId = mountSpec.frameId;
    linkId = mountSpec.linkId;
    link = mountSpec.link;
    mount = materia.robot.core.SensorMount(mountSpec.position, mountSpec.rotation);
    this.position = mount.position;
    this.rotation = mount.rotation;
    updateRate = options?.updateRate ?? 0.0;
    rayCount = options?.rayCount ?? 8;
    maxRange = options?.maxRange ?? 10.0;
    noiseStddev = options?.noiseStddev ?? 0.0;
    noiseSeed = options?.noiseSeed ?? 1;
    startAngleRadians = options?.startAngleRadians ?? 0.0;
    fieldOfViewRadians = options?.fieldOfViewRadians ?? Math.PI * 2.0;
    joint = options?.joint ?? -1;
    windowLower = options?.windowLower ?? 0.0;
    windowUpper = options?.windowUpper ?? 0.0;
    hysteresis = options?.hysteresis ?? 0.0;
    final zoneBoxes = options?.zoneBoxes;
    this.zoneBoxes = zoneBoxes == null ? null : ImmutableFloatArray(zoneBoxes);
    this.supply = options?.supply;
    this.camera = options?.camera;
  }

  /**
   * True for authored sensors whose observations come from outside the native
   * runtime (a camera driver, a GNSS receiver) and are published through
   * `RobotRuntime.publishSensorFrame` against their authored mount.
   */
  public static function isExternalKind(kind:String):Bool return kind == "camera"
    || kind == "gnss_pose" || kind == "digital_input" || kind == "analog_input" || kind == "presence_input"
    || kind == "zone_input" || kind == "trip_switch" || kind == "tool_contact" || kind == "force_torque"
    || kind == "tool_vacuum_kpa" || kind == "tool_weld" || kind == "tool_heater" || kind == "pressure_input"
    || kind == materia.robot.tool.ScrewdriverContract.SENSOR_KIND;

  /** True for sensors the native runtime samples itself. */
  public static function isNativeKind(kind:String):Bool return kind == "joint_encoder" || kind == "imu" || kind
    == "lidar" || kind == "joint_switch" || kind == "at_speed" || kind == "presence" || kind == "brake_released";

  public var external:Bool {
    get return isExternalKind(kind);
  }

  public function nativeValue():rk_sensor_config {
    final value = new rk_sensor_config();
    value.set_kind(switch kind {
      case "joint_encoder":
        1;
      case "imu":
        2;
      case "lidar":
        3;
      case "joint_switch":
        4;
      case "at_speed":
        5;
      case "presence":
        6;
      case "brake_released":
        7;
      default:
        throw "Unsupported sensor kind";
    });
    value.set_link(link);
    for (i in 0...3) value.set_position(i, position.get(i));
    for (i in 0...4) value.set_rotation(i, rotation.get(i));
    value.set_update_rate(updateRate);
    value.set_ray_count(rayCount);
    value.set_max_range(maxRange);
    value.set_noise_stddev(noiseStddev);
    value.set_noise_seed(noiseSeed);
    value.set_start_angle(startAngleRadians);
    value.set_field_of_view(fieldOfViewRadians);
    return value;
  }

  public static function defaults(root:Int, linkId:String):Array<RobotRuntimeSensorBlueprint> {
    return [for (kind in ["joint_encoder", "imu", "lidar"]) RobotRuntimeSensorBlueprint(kind == "joint_encoder"
      ? "joint_encoders" : kind,
      kind,
      {
        frameId: linkId,
        linkId: linkId,
        link: root,
        position: [0.0, 0.0, 0.0],
        rotation: [0.0, 0.0, 0.0, 1.0]
      })];
  }
}
