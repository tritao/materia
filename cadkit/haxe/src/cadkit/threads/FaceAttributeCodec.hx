package cadkit.threads;

import cadkit.threads.SurfaceDetail.DisplayBinding;
import cadkit.threads.SurfaceDetail.DisplaySpec;
import materia.project.ThreadSpecData.ThreadHand;
import materia.project.ThreadSpecData.ThreadProfile;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;

/**
 * Exact bytes for a shape's face attributes (threads and surface details), which CadKit keeps in Haxe beside the native
 * B-rep. Part of `Shape.toBytes`; a damaged buffer throws.
 */
class FaceAttributeCodec {
  static final version = 1;

  public static function encode(attributes:Array<ThreadedFace>):Bytes {
    var out = new BytesBuffer();
    out.addInt32(version);
    out.addInt32(attributes.length);
    for (attribute in attributes) {
      text(out, attribute.faceName);
      var spec = attribute.spec;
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
      var length = attribute.length;
      out.addByte(length == null ? 0 : 1);
      if (length != null) out.addDouble(length);
      var detail = attribute.detail;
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
    var input = new ByteCursor(bytes);
    if (input.readInt32() != version) throw "Unsupported face attribute bytes";
    var count = input.readInt32();
    if (count < 0 || count > bytes.length) throw "Damaged face attribute bytes";
    var result:Array<ThreadedFace> = [];
    for (_ in 0...count) {
      var faceName = readText(input, bytes);
      var designation = readText(input, bytes);
      var majorDiameter = input.readDouble(), pitch = input.readDouble();
      var starts = input.readInt32();
      var hand = switch input.readByte() {
        case 1:
          ThreadHand.RightHand;
        case 2:
          ThreadHand.LeftHand;
        default:
          throw "Damaged face attribute bytes";
      };
      var internal = flag(input);
      var toleranceClass = readText(input, bytes);
      var profile = switch input.readByte() {
        case 1:
          ThreadProfile.Metric;
        case 2:
          ThreadProfile.Trapezoidal;
        case 3:
          ThreadProfile.Acme;
        case 4:
          ThreadProfile.Ball;
        default:
          throw "Damaged face attribute bytes";
      };
      var spec = new ThreadSpec(designation, majorDiameter, pitch, starts, hand, internal, toleranceClass, profile);
      var start = input.readDouble();
      var direction = input.readInt32();
      var length:Null<Float> = flag(input) ? input.readDouble() : null;
      var detail:Null<SurfaceDetail> = switch input.readByte() {
        case 0:
          null;
        case 1:
          Knurl(input.readInt32(), input.readDouble());
        case 2:
          var divisions = input.readInt32(), numberedEvery = input.readInt32();
          var slant = input.readDouble(), endRadius = input.readDouble();
          Graduation(divisions, numberedEvery, slant, endRadius);
        case 3:
          var width = input.readDouble(), height = input.readDouble();
          var offsetX = input.readDouble(), offsetY = input.readDouble();
          var source = readText(input, bytes), profileName = readText(input, bytes);
          var bindingCount = input.readInt32();
          if (bindingCount < 0 || bindingCount > bytes.length) throw "Damaged face attribute bytes";
          var bindings = [for (_ in 0...bindingCount) {
            var signal = readText(input, bytes);
            new DisplayBinding(signal, readText(input, bytes));
          }];
          var channel = readText(input, bytes);
          Display(new DisplaySpec(width,
            height, offsetX, offsetY, source, profileName, bindings, channel, flag(input)));
        default:
          throw "Damaged face attribute bytes";
      };
      result.push(new ThreadedFace(faceName, spec, start, direction, length, detail));
    }
    if (!input.atEnd()) throw "Trailing face attribute bytes";
    return result;
  }

  static function text(out:BytesBuffer, value:String):Void {
    out.addInt32(Bytes.ofString(value).length);
    out.addString(value);
  }

  static function readText(input:ByteCursor, bytes:Bytes):String {
    var length = input.readInt32();
    if (length < 0 || length > bytes.length) throw "Damaged face attribute bytes";
    return input.readString(length);
  }

  static function flag(input:ByteCursor):Bool return switch input.readByte() {
    case 0:
      false;
    case 1:
      true;
    default:
      throw "Damaged face attribute bytes";
  };
}

private class ByteCursor {
  final bytes:Bytes;
  var pos = 0;

  public function new(bytes:Bytes) this.bytes = bytes;

  public inline function atEnd():Bool return pos == bytes.length;

  public function readByte():Int {
    if (pos + 1 > bytes.length) throw "Damaged face attribute bytes";
    return bytes.get(pos++);
  }

  public function readInt32():Int {
    if (pos + 4 > bytes.length) throw "Damaged face attribute bytes";
    var value = bytes.getInt32(pos);
    pos += 4;
    return value;
  }

  public function readDouble():Float {
    if (pos + 8 > bytes.length) throw "Damaged face attribute bytes";
    var value = bytes.getDouble(pos);
    pos += 8;
    return value;
  }

  public function readString(length:Int):String {
    if (length < 0 || pos + length > bytes.length) throw "Damaged face attribute bytes";
    var value = bytes.getString(pos, length);
    pos += length;
    return value;
  }
}
