package robotkit.core;

import robotkit.streams.CameraImage;

import std.Int64;
import std.collections.ReadonlyArray;
/** One immutable sensor observation shared by simulated and remote robots. */
class SensorFrame {
  static final DEFAULT_MOUNT_POSITION:ImmutableFloatArray = ImmutableFloatArray.wrapOwned([0.0, 0.0, 0.0]);
  static final DEFAULT_MOUNT_ROTATION:ImmutableFloatArray = ImmutableFloatArray.wrapOwned([0.0, 0.0, 0.0, 1.0]);
  public final receivedTimestampNs:Int64;
  public final values:ImmutableFloatArray;
  public final mountPosition:ImmutableFloatArray;
  public final mountRotation:ImmutableFloatArray;
  /** Pixels for camera observations; immutable, so copies share it. */
  public final image:Null<CameraImage>;

  public function new(public final sensorId:String,
      public final kind:String,
      public final frameId:String,
      public final sequence:Int64,
      public final sourceTimestampNs:Int64,
      values:ReadonlyArray<Float>,
      ?receivedTimestampNs:Int64,
      public final linkId:String = "",
      ?mountPosition:Array<Float>,
      ?mountRotation:Array<Float>,
      public final sourceClockId:String = "unspecified",
      public final receivedClockId:String = "robotkit.monotonic",
      ?image:CameraImage,
      ?sharedMount:SensorMount,
      ?valuesOwned:ImmutableFloatArray,
      ?mountPositionOwned:ImmutableFloatArray,
      ?mountRotationOwned:ImmutableFloatArray) {
    this.receivedTimestampNs = receivedTimestampNs ?? Int64.ofInt(0);
    this.values = valuesOwned ?? ImmutableFloatArray.copyOf(values);
    this.mountPosition = mountPositionOwned ?? (if (sharedMount == null)(if (mountPosition == null)
      DEFAULT_MOUNT_POSITION else ImmutableFloatArray(mountPosition)) else sharedMount.position);
    this.mountRotation = mountRotationOwned ?? (if (sharedMount == null)(if (mountRotation == null)
      DEFAULT_MOUNT_ROTATION else ImmutableFloatArray(mountRotation)) else sharedMount.rotation);
    this.image = image;
  }

  /** The frame itself: it is immutable, so a copy could never differ from it. */
  public function copy():SensorFrame return this;
}
