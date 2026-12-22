package bimkit;

import cadkit.parametric.QuantityKind;
import cadkit.parametric.TypedProperty;
import cadkit.parametric.UnitConversion;
import std.text.StringBuilder;

/** Low-level ISO-10303-21 STEP writer, escaping, timestamp, GUID, and unit helpers for `IfcExporter`. */
@:allow(bimkit)
class IfcStepWriter {
  static inline var LengthScale:Float = 0.001;
  static inline var AreaScale:Float = 0.000001;
  static inline var VolumeScale:Float = 0.000000001;
  static inline var Alphabet:String = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$";

  final entities:Array<String>;
  var nextId:Int;

  function new() {
    entities = [];
    nextId = 1;
  }

  function add(type:String, arguments:Array<String>):Int {
    var id = nextId++;
    entities.push("#" + id + "=" + type + "(" + arguments.join(",") + ");");
    return id;
  }

  function render(timestamp:String):String {
    var output = new StringBuilder();
    output.append("ISO-10303-21;\nHEADER;\n");
    output.append("FILE_DESCRIPTION(('ViewDefinition [ReferenceView_V1.2]'),'2;1');\n");
    output.append("FILE_NAME('cadkit.ifc',"
      + string(timestamp) + ",('CadKit'),('CadKit'),'CadKit BIM exporter','CadKit','');\n");
    output.append("FILE_SCHEMA(('IFC4'));\nENDSEC;\nDATA;\n");
    for (entity in entities) {
      output.append(entity);
      output.append("\n");
    }
    output.append("ENDSEC;\nEND-ISO-10303-21;\n");
    return output.toString();
  }

  static function string(value:String):String {
    var output = new StringBuilder();
    output.append("'");
    var unicode = new StringBuilder();
    function flushUnicode():Void {
      var contents = unicode.toString();
      if (contents.length > 0) {
        output.append("\\X2\\");
        output.append(contents);
        output.append("\\X0\\");
        unicode = new StringBuilder();
      }
    }
    for (index in 0...value.length) {
      var code = value.charCodeAt(index);
      if (code >= 32 && code <= 126) {
        flushUnicode();
        var character = value.charAt(index);
        if (character == "'") output.append("''");
        else if (character == "\\") output.append("\\\\");
        else output.append(character);
      } else if (code == 10 || code == 13 || code == 9) {
        flushUnicode();
        output.append(code == 9 ? "\\X09\\" : code == 10 ? "\\X0A\\" : "\\X0D\\");
      } else {
        var hex = std.text.Format.hex(code, 4).toUpperCase();
        unicode.append(hex.toUpperCase());
      }
    }
    flushUnicode();
    output.append("'");
    return output.toString();
  }

  static function timestampToUnix(value:String):String {
    var pattern = std.regex.Regex.compile("^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})$").unwrap();
    var rawMatched = pattern.find(value);
    if (rawMatched == null) throw new BimError("IFC timestamp must use YYYY-MM-DDTHH:MM:SS");
    var matched = rawMatched;
    function parseGroup(index:Int):Null<Int> {
      var group = matched.group(index);
      return group == null ? null : (switch Int.parse(group.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
    }
    var year = parseGroup(1);
    var month = parseGroup(2);
    var day = parseGroup(3);
    var hour = parseGroup(4);
    var minute = parseGroup(5);
    var second = parseGroup(6);
    if (year == null || month == null || day == null || hour == null
      || minute == null || second == null || year < 1 || month < 1 || month > 12 || day < 1 || day > daysInMonth(year,
      month) || hour > 23
      || minute > 59 || second > 59) throw new BimError("IFC timestamp contains an invalid calendar date or time");

    // Convert the validated Gregorian date to Unix seconds without local-timezone
    // APIs, so the STEP header and OwnerHistory remain reproducible on every host.
    var adjustedYear:Float = year - (month <= 2 ? 1 : 0);
    var era = Math.floor(adjustedYear / 400);
    var yearOfEra = adjustedYear - era * 400;
    var shiftedMonth = month + (month > 2 ? -3 : 9);
    var dayOfYear = Math.floor((153 * shiftedMonth + 2) / 5) + day - 1;
    var dayOfEra = yearOfEra * 365 + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100) + dayOfYear;
    var daysSinceEpoch = era * 146097 + dayOfEra - 719468;
    var secondsSinceEpoch = daysSinceEpoch * 86400 + hour * 3600 + minute * 60 + second;
    return integerString(secondsSinceEpoch);
  }

  static function daysInMonth(year:Int, month:Int):Int {
    return switch month {
      case 4, 6, 9, 11:
        30;
      case 2:
        (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28;
      default:
        31;
    };
  }

  static function integerString(value:Float):String {
    if (!Math.isFinite(value)
      || value != Math.floor(value)) throw new BimError("IFC timestamp cannot be represented as whole seconds");
    var negative = value < 0;
    var remaining = Math.abs(value);
    var result = "";
    do {
      var quotient = Math.floor(remaining / 10);
      var digit = (remaining - quotient * 10).toInt();
      result = '$digit' + result;
      remaining = quotient;
    } while (remaining >= 1);
    return negative ? "-" + result : result;
  }

  /** A compressed IFC GUID from `key`: the first 128 bits of its SHA-256, as 22 base-64 digits (the first holds two bits). */
  static function ifcGuid(key:String):String {
    var digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(key)).toHex(), result = new StringBuilder();
    for (character in 0...22) {
      var value = 0;
      for (bit in 0...6) {
        var sourceBit = character * 6 + bit - 4;
        value = value << 1;
        if (sourceBit >= 0 && sourceBit < 128) {
          var nibble = (switch Int.parse(digest.charAt(sourceBit >> 2).trim(), 16) {
            case Ok(v): v;
            case Err(_): null;
          });
          if (nibble == null) throw new BimError("Invalid SHA-256 hex digest");
          value = value | ((nibble >> (3 - (sourceBit & 3))) & 1);
        }
      }
      result.append(Alphabet.charAt(value));
    }
    return result.toString();
  }

  static function validIfcGuid(value:String):Bool return value != null
    && std.regex.Regex.compile("^[0-3][0-9A-Za-z_$]{21}$").unwrap().isMatch(value);

  static function toMeters(value:Float, unit:Null<String>):Float {
    if (unit == null) throw new BimError("IFC length value is missing its unit");
    return UnitConversion.toCanonical(value, QuantityKind.Length, unit) * LengthScale;
  }

  static function toSquareMeters(value:Float, unit:Null<String>):Float {
    if (unit == null) throw new BimError("IFC area value is missing its unit");
    return UnitConversion.toCanonical(value, QuantityKind.Area, unit) * AreaScale;
  }

  static function toCubicMeters(value:Float, unit:Null<String>):Float {
    if (unit == null) throw new BimError("IFC volume value is missing its unit");
    return UnitConversion.toCanonical(value, QuantityKind.Volume, unit) * VolumeScale;
  }

  static function realOrNull(value:Float):String return real(toMeters(value, "mm"));

  static function real(value:Float):String {
    if (!Math.isFinite(value)) throw new BimError("IFC numeric value must be finite");
    var result = '$value';
    if (result.indexOf(".") < 0 && result.indexOf("e") < 0 && result.indexOf("E") < 0) result += ".";
    return result.replace("e", "E").replace("e+", "E+");
  }

  static function idSet(values:Array<Int>):String {
    var unique:Array<String> = [];
    var seen = new Map<Int, Bool>();
    for (value in values) if (!seen.exists(value)) {
      seen.set(value, true);
      unique.push("#" + value);
    }
    return "(" + unique.join(",") + ")";
  }

  static function sortedKeys<T>(map:Map<String, T>):Array<String> {
    var keys = [for (key in map.keys()) key];
    std.Comparison.sort(keys);
    return keys;
  }

  static function afterLastDot(value:String):String {
    var index = value.lastIndexOf(".");
    return index < 0 ? value : value.substr(index + 1);
  }
}

@:allow(bimkit)
class IfcBoxDimensions {
  final width:Float;
  final depth:Float;
  final height:Float;

  function new(width:Float, depth:Float, height:Float) {
    this.width = width;
    this.depth = depth;
    this.height = height;
  }
}

@:allow(bimkit)
class IfcPsetOwner {
  final key:String;
  final entityId:Int;
  final properties:Array<TypedProperty>;

  function new(key:String, entityId:Int, properties:Array<TypedProperty>) {
    this.key = key;
    this.entityId = entityId;
    this.properties = properties;
  }
}

@:allow(bimkit)
class IfcFillingPlacement {
  final placement:Int;

  function new(placement:Int) {
    this.placement = placement;
  }
}
