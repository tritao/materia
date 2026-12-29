package materia.robot.protocol;

import materia.robot.streams.CameraImage;
import std.bytes.Bytes;

/** Decoded CameraFrame metadata paired with owned bytes resolved from its attachment. */
class CameraFrameData {
  public final frame:CameraFrame;
  final pixelBytes:Bytes;

  public function new(frame:CameraFrame, pixels:Bytes, offset:Int = 0, length:Int = -1) {
    if (frame == null || pixels == null) throw "Camera frame data requires metadata and pixel bytes";
    final resolvedLength = length < 0 ? pixels.length - offset : length;
    if (offset < 0 || offset > pixels.length || resolvedLength <= 0
      || resolvedLength > pixels.length - offset) {
      throw "Camera frame data references bytes outside the pixel buffer";
    }
    this.frame = CameraFrame({
      robotId: frame.robotId,
      sensorId: frame.sensorId,
      kind: frame.kind,
      frameId: frame.frameId,
      sequence: frame.sequence,
      sourceTimestampNs: frame.sourceTimestampNs,
      receivedTimestampNs: frame.receivedTimestampNs,
      width: frame.width,
      height: frame.height,
      format: frame.format,
      pixels: frame.pixels,
      linkId: frame.linkId,
      mountPosition: frame.mountPosition,
      mountRotation: frame.mountRotation,
      sourceClockId: frame.sourceClockId,
      receivedClockId: frame.receivedClockId
    });
    pixelBytes = copySlice(pixels, offset, resolvedLength);
  }

  /** Returns a separate copy of the resolved attachment. */
  public function pixels():Bytes return copyBytes(pixelBytes);

  /** Returns an owned world image while copying directly from retained bytes. */
  public function image():CameraImage {
    final encoding = switch frame.format {
      case PixelFormat.RGB8:
        "rgb8";
      case PixelFormat.Depth32F:
        "depth32f";
      case PixelFormat.JPEG:
        "jpeg";
      case _:
        throw "Camera frame has an unsupported pixel format";
    };
    return CameraImage(frame.width, frame.height, encoding, pixelBytes);
  }

  static function copySlice(source:Bytes, offset:Int, length:Int):Bytes {
    final result = Bytes.alloc(length);
    result.blit(0, source, offset, length);
    return result;
  }

  static function copyBytes(source:Bytes):Bytes {
    final result = Bytes.alloc(source.length);
    result.blit(0, source, 0, source.length);
    return result;
  }
}
