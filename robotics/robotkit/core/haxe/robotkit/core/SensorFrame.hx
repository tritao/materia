package robotkit.core;

import robotkit.streams.CameraImage;

import std.Int64;
import std.collections.ReadonlyArray;
/** One immutable sensor observation shared by simulated and remote robots. */
class SensorFrame {
  static final DEFAULT_MOUNT_POSITION:ImmutableFloatArray = ImmutableFloatArray.wrapOwned([0.0, 0.0, 0.0]);
  static final DEFAULT_MOUNT_ROTATION:ImmutableFloatArray = ImmutableFloatArray.wrapOwned([0.0, 0.0, 0.0, 1.0]);
  public final sensorId:String;
  public final kind:String;
  public final frameId:String;
  public final sequence:Int64;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;
  public final values:ImmutableFloatArray;
  public final linkId:String;
  public final mountPosition:ImmutableFloatArray;
  public final mountRotation:ImmutableFloatArray;
  /** Pixels for camera observations; immutable, so copies share it. */
  public final image:Null<CameraImage>;

  public function new(sensorId:String,
      kind:String,
      frameId:String,
      sequence:Int64,
      sourceTimestampNs:Int64,
      values:ReadonlyArray<Float>,
      ?receivedTimestampNs:Int64,
      ?linkId:String = "",
      ?mountPosition:Array<Float>,
      ?mountRotation:Array<Float>,
      ?sourceClockId:String = "unspecified",
      ?receivedClockId:String = "robotkit.monotonic",
      ?image:CameraImage,
      ?sharedMount:SensorMount,
      ?valuesOwned:ImmutableFloatArray,
      ?mountPositionOwned:ImmutableFloatArray,
      ?mountRotationOwned:ImmutableFloatArray) {
    this.sensorId = sensorId;
    this.kind = kind;
    this.frameId = frameId;
    this.sequence = sequence;
    this.sourceTimestampNs = sourceTimestampNs;
    this.receivedTimestampNs = receivedTimestampNs == null ? Int64.ofInt(0) : receivedTimestampNs;
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
    this.values = valuesOwned != null ? valuesOwned : ImmutableFloatArray.copyOf(values);
    this.linkId = linkId;
    this.mountPosition = mountPositionOwned != null ? mountPositionOwned
      : (sharedMount == null ? (mountPosition == null ? DEFAULT_MOUNT_POSITION : new ImmutableFloatArray(mountPosition))
      : sharedMount.position);
    this.mountRotation = mountRotationOwned != null ? mountRotationOwned
      : (sharedMount == null ? (mountRotation == null ? DEFAULT_MOUNT_ROTATION : new ImmutableFloatArray(mountRotation))
      : sharedMount.rotation);
    this.image = image;
  }

  /** The frame itself: it is immutable, so a copy could never differ from it. */
  public function copy():SensorFrame return this;
}
