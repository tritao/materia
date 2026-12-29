package materia.robot.core;

import materia.robot.streams.CameraImage;

import std.Int64;
import std.collections.ReadonlyArray;
/** Optional receipt timing, mount geometry, clocks, camera image, and pre-owned buffers for a SensorFrame. */
typedef SensorFrameOptions = {
  ?receivedTimestampNs:Int64,
  ?linkId:String,
  ?mountPosition:Array<Float>,
  ?mountRotation:Array<Float>,
  ?sourceClockId:String,
  ?receivedClockId:String,
  ?image:CameraImage,
  ?sharedMount:SensorMount,
  ?valuesOwned:ImmutableFloatArray,
  ?mountPositionOwned:ImmutableFloatArray,
  ?mountRotationOwned:ImmutableFloatArray
}

/** One immutable sensor observation shared by simulated and remote robots. */
class SensorFrame {
  static final DEFAULT_MOUNT_POSITION:ImmutableFloatArray = ImmutableFloatArray.wrapOwned([0.0, 0.0, 0.0]);
  static final DEFAULT_MOUNT_ROTATION:ImmutableFloatArray = ImmutableFloatArray.wrapOwned([0.0, 0.0, 0.0, 1.0]);
  public final receivedTimestampNs:Int64;
  public final linkId:String;
  public final sourceClockId:String;
  public final receivedClockId:String;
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
      ?options:SensorFrameOptions) {
    final sharedMount = options?.sharedMount;
    final mountPosition = options?.mountPosition;
    final mountRotation = options?.mountRotation;
    this.receivedTimestampNs = options?.receivedTimestampNs ?? Int64.ofInt(0);
    this.linkId = options?.linkId ?? "";
    this.sourceClockId = options?.sourceClockId ?? "unspecified";
    this.receivedClockId = options?.receivedClockId ?? "robotkit.monotonic";
    this.values = options?.valuesOwned ?? ImmutableFloatArray.copyOf(values);
    this.mountPosition = options?.mountPositionOwned ?? (if (sharedMount == null)(if (mountPosition == null)
      DEFAULT_MOUNT_POSITION else ImmutableFloatArray(mountPosition)) else sharedMount.position);
    this.mountRotation = options?.mountRotationOwned ?? (if (sharedMount == null)(if (mountRotation == null)
      DEFAULT_MOUNT_ROTATION else ImmutableFloatArray(mountRotation)) else sharedMount.rotation);
    this.image = options?.image;
  }

  /** The frame itself: it is immutable, so a copy could never differ from it. */
  public function copy():SensorFrame return this;
}
