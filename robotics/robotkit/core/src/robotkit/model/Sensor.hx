package robotkit.model;

/** A camera's nominal pinhole model: pixels, with pixel centres at integer coordinates and the origin top left. */
class CameraIntrinsics {
  public final width:Int;
  public final height:Int;
  public final fx:Float;
  public final fy:Float;
  public final cx:Float;
  public final cy:Float;

  public function new(width:Int, height:Int, fx:Float, fy:Float, cx:Float, cy:Float) {
    if (width < 1 || height < 1 || !(fx > 0) || !(fy > 0) || !Math.isFinite(fx + fy + cx + cy))
      throw "Camera intrinsics need an image and finite, positive focal lengths";
    this.width = width;
    this.height = height;
    this.fx = fx;
    this.fy = fy;
    this.cx = cx;
    this.cy = cy;
  }
}

class Sensor {
  public final id:SensorId;
  public var name:String;
  public final kind:String;
  public var updateRate:Float;
  /** Null mounts at the root link origin; otherwise references a model frame. */
  public var frame:Null<Frame>;
  public var rayCount:Int = 8;
  public var maxRange:Float = 10.0;
  /** A `zone_input`'s boxes in its frame: six numbers per box, its centre and half extents, in metres. */
  public var zoneBoxes:Null<Array<Float>>;
  /** The part this sensor plays in its controller's interlock, such as a CNC robot interface's door switch. */
  public var role:Null<String>;
  /** Joint read by a native switch or speed sensor. */
  public var joint:Null<String>;
  /**
   * The fluid supply a `pressure_input` watches: on at or above `windowLower` Pa, off again below
   * `windowLower - hysteresis`.
   */
  public var supply:Null<String>;
  /** Switch position window in SI units; for `at_speed`, lower is fractional speed tolerance. */
  public var windowLower:Float = 0.0;
  public var windowUpper:Float = 0.0;
  /** Switch position hysteresis in SI units; for `at_speed`, fractional speed hysteresis. */
  public var hysteresis:Float = 0.0;
  /** Bearing of the first LiDAR ray in the sensor frame. */
  public var startAngleRadians:Float = 0.0;
  /** Angular coverage. The default is one full revolution. */
  public var fieldOfViewRadians:Float = Math.PI * 2.0;
  public var noiseStddev:Float = 0.0;
  public var noiseSeed:Int = 1;
  /** A `camera`'s nominal image size and intrinsics; its frame looks along +X with +Z up. */
  public var camera:Null<CameraIntrinsics>;

  public function new(name:String, kind:String, updateRate:Float = 0.0, ?id:SensorId) {
    // Authors can use the initial name once; imports pass the stored ID.
    this.id = id ?? name;
    this.name = name;
    this.kind = kind;
    this.updateRate = updateRate;
  }

  /** Whether `boxes` holds one or more boxes of a finite centre and three positive half extents. */
  public static function validZoneBoxes(boxes:Null<Array<Float>>):Bool {
    if (boxes == null || boxes.length == 0 || boxes.length % 6 != 0) return false;
    for (index in 0...boxes.length) {
      if (!Math.isFinite(boxes[index])
        || (index % 6 >= 3 && !(boxes[index] > 0.0))) {
        return false;
      }
    }
    return true;
  }
}
