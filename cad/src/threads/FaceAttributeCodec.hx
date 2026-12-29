package materia.cad.threads;

import materia.cad.threads.SurfaceDetail.DisplayBinding;
import materia.cad.threads.SurfaceDetail.DisplaySpec;
import materia.project.ThreadSpecData.ThreadHand;
import materia.project.ThreadSpecData.ThreadProfile;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.collections.ReadonlyArray;

/**
 * Exact bytes for a shape's face attributes (threads and surface details), which CadKit keeps in Haxe beside the native
 * B-rep. Part of `Shape.toBytes`; a damaged buffer throws.
 */
class FaceAttributeCodec {
  static final version = 1;

  public static function encode(attributes:ReadonlyArray<ThreadedFace>):Bytes {
    final out = BytesBuffer();
    out.addInt32(version);
    out.addInt32(attributes.length);
    for (attribute in attributes) {
      text(out, attribute.faceName);
      final spec = attribute.spec;
      text(out, spec.designation);
      out.addDouble(spec.majorDiameter);
      out.addDouble(spec.pitch);
      out.addInt32(spec.starts);
      out.addByte(switch spec.hand {
        case RightHand:
          1;
        case LeftHand:
          2;
      });
      out.addByte(spec.internal ? 1 : 0);
      text(out, spec.toleranceClass);
      out.addByte(switch spec.profile {
        case Metric:
          1;
        case Trapezoidal:
          2;
        case Acme:
          3;
        case Ball:
          4;
      });
      out.addDouble(attribute.start);
      out.addInt32(attribute.direction);
      final length = attribute.length;
      out.addByte(length == null ? 0 : 1);
      if (length != null) out.addDouble(length);
      final detail = attribute.detail;
      if (detail == null) out.addByte(0) else switch detail {
        case Knurl(teeth, depth):
          out.addByte(1);
          out.addInt32(teeth);
          out.addDouble(depth);
        case Graduation(divisions, numberedEvery, slant, endRadius):
          out.addByte(2);
          out.addInt32(divisions);
          out.addInt32(numberedEvery);
          out.addDouble(slant);
          out.addDouble(endRadius);
        case Display(display):
          out.addByte(3);
          out.addDouble(display.width);
          out.addDouble(display.height);
          out.addDouble(display.offsetX);
          out.addDouble(display.offsetY);
          text(out, display.source);
          text(out, display.profile);
          out.addInt32(display.bindings.length);
          for (binding in display.bindings) {
            text(out, binding.signal);
            text(out, binding.joint);
          }
          text(out, display.channel);
          out.addByte(display.round ? 1 : 0);
      }
    }
    return out.getBytes();
  }

  public static function decode(bytes:Bytes):Array<ThreadedFace> {
    return switch tryDecode(bytes) {
      case Ok(attributes): attributes;
      case Err(reason): throw Exception(reason);
    };
  }

  /** Non-throwing decode for cache/persistence boundaries. */
  public static function tryDecode(bytes:Bytes):Result<Array<ThreadedFace>, String> {
    final input = ByteCursor(bytes);
    final header = input.tryReadInt32();
    if (header == null) return Err("Damaged face attribute bytes");
    if (header != version) return Err("Unsupported face attribute bytes");
    final count = input.tryReadInt32();
    if (count == null || count < 0 || count > bytes.length) return Err("Damaged face attribute bytes");
    final result:Array<ThreadedFace> = [];
    for (_ in 0...count) {
      final faceName = tryReadText(input, bytes);
      final designation = tryReadText(input, bytes);
      final majorDiameter = input.tryReadDouble();
      final pitch = input.tryReadDouble();
      final starts = input.tryReadInt32();
      final handTag = input.tryReadByte();
      if (faceName == null || designation == null || majorDiameter == null || pitch == null || starts == null
        || handTag == null) {
        return Err("Damaged face attribute bytes");
      }
      final hand = switch handTag {
        case 1:
          ThreadHand.RightHand;
        case 2:
          ThreadHand.LeftHand;
        default:
          return Err("Damaged face attribute bytes");
      };
      final internal = tryFlag(input);
      final toleranceClass = tryReadText(input, bytes);
      final profileTag = input.tryReadByte();
      if (internal == null || toleranceClass == null || profileTag == null) return Err("Damaged face attribute bytes");
      final profile = switch profileTag {
        case 1:
          ThreadProfile.Metric;
        case 2:
          ThreadProfile.Trapezoidal;
        case 3:
          ThreadProfile.Acme;
        case 4:
          ThreadProfile.Ball;
        default:
          return Err("Damaged face attribute bytes");
      };
      final spec = ThreadSpec(designation, majorDiameter, pitch, {
        starts: starts,
        hand: hand,
        internal: internal,
        toleranceClass: toleranceClass,
        profile: profile
      });
      final start = input.tryReadDouble();
      final direction = input.tryReadInt32();
      final hasLength = tryFlag(input);
      if (start == null || direction == null || hasLength == null) return Err("Damaged face attribute bytes");
      var length:Null<Float> = null;
      if (hasLength) {
        length = input.tryReadDouble();
        if (length == null) return Err("Damaged face attribute bytes");
      }
      final detailTag = input.tryReadByte();
      if (detailTag == null) return Err("Damaged face attribute bytes");
      final detail:Null<SurfaceDetail> = switch detailTag {
        case 0:
          null;
        case 1:
          final teeth = input.tryReadInt32();
          final depth = input.tryReadDouble();
          if (teeth == null || depth == null) return Err("Damaged face attribute bytes");
          Knurl(teeth, depth);
        case 2:
          final divisions = input.tryReadInt32();
          final numberedEvery = input.tryReadInt32();
          final slant = input.tryReadDouble();
          final endRadius = input.tryReadDouble();
          if (divisions == null || numberedEvery == null || slant == null
            || endRadius == null) {
            return Err("Damaged face attribute bytes");
          }
          Graduation(divisions, numberedEvery, slant, endRadius);
        case 3:
          final width = input.tryReadDouble();
          final height = input.tryReadDouble();
          final offsetX = input.tryReadDouble();
          final offsetY = input.tryReadDouble();
          final source = tryReadText(input, bytes);
          final profileName = tryReadText(input, bytes);
          final bindingCount = input.tryReadInt32();
          if (width == null || height == null || offsetX == null || offsetY == null || source == null
            || profileName == null || bindingCount == null || bindingCount < 0
            || bindingCount > bytes.length) {
            return Err("Damaged face attribute bytes");
          }
          final bindings:Array<DisplayBinding> = [];
          for (_ in 0...bindingCount) {
            final signal = tryReadText(input, bytes);
            final joint = tryReadText(input, bytes);
            if (signal == null || joint == null) return Err("Damaged face attribute bytes");
            bindings.push(DisplayBinding(signal, joint));
          }
          final channel = tryReadText(input, bytes);
          final round = tryFlag(input);
          if (channel == null || round == null) return Err("Damaged face attribute bytes");
          Display(DisplaySpec(width, height, source, profileName, bindings, {
            offsetX: offsetX,
            offsetY: offsetY,
            channel: channel,
            round: round
          }));
        default:
          return Err("Damaged face attribute bytes");
      };
      result.push(ThreadedFace(faceName, spec, start, direction, length, detail));
    }
    if (!input.atEnd()) return Err("Trailing face attribute bytes");
    return Ok(result);
  }

  static function text(out:BytesBuffer, value:String):Void {
    out.addInt32(Bytes.ofString(value).length);
    out.addString(value);
  }

  static function tryReadText(input:ByteCursor, bytes:Bytes):Null<String> {
    final length = input.tryReadInt32();
    if (length == null || length < 0 || length > bytes.length) return null;
    return input.tryReadString(length);
  }

  static function tryFlag(input:ByteCursor):Null<Bool> {
    final value = input.tryReadByte();
    if (value == null) return null;
    return switch value {
      case 0:
        false;
      case 1:
        true;
      default:
        null;
    };
  }
}

private class ByteCursor {
  final bytes:Bytes;
  var pos = 0;

  public function new(bytes:Bytes) this.bytes = bytes;

  public inline function atEnd():Bool return pos == bytes.length;

  public function tryReadByte():Null<Int> {
    if (pos + 1 > bytes.length) return null;
    return bytes.get(pos++);
  }

  public function tryReadInt32():Null<Int> {
    if (pos + 4 > bytes.length) return null;
    final value = bytes.getInt32(pos);
    pos += 4;
    return value;
  }

  public function tryReadDouble():Null<Float> {
    if (pos + 8 > bytes.length) return null;
    final value = bytes.getDouble(pos);
    pos += 8;
    return value;
  }

  public function tryReadString(length:Int):Null<String> {
    if (length < 0 || pos + length > bytes.length) return null;
    final value = bytes.getString(pos, length);
    pos += length;
    return value;
  }
}
