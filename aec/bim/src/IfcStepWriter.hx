package materia.bim;

import std.text.StringBuilder;

/** Pure-data ISO 10303-21 STEP writer, GUID generator, and formatting utilities for IFC4 export. */
internal class IfcStepWriter {
  public static inline final LengthScale:Float = 0.001;
  public static inline final AreaScale:Float = 0.000001;
  public static inline final VolumeScale:Float = 0.000000001;
  public static inline final OpeningOverlap:Float = 1.0;
  static inline final Alphabet:String = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$";

  final entities:Array<String> = [];
  var nextId:Int = 1;

  public function new() {}

  public function add(type:String, arguments:Array<String>):Int {
    final id = nextId++;
    entities.push("#" + id + "=" + type + "(" + arguments.join(",") + ");");
    return id;
  }

  public function render(timestamp:String):String {
    final output = StringBuilder();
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

  public static function string(value:String):String {
    final output = StringBuilder();
    output.append("'");
    var unicode = StringBuilder();
    function flushUnicode():Void {
      final contents = unicode.toString();
      if (contents != "") {
        output.append("\\X2\\");
        output.append(contents);
        output.append("\\X0\\");
        unicode = StringBuilder();
      }
    }
    for (code in value.utf16Units()) {
      if (code >= 32 && code <= 126) {
        flushUnicode();
        if (code == "'".code) output.append("''");
        else if (code == "\\".code) output.append("\\\\");
        else output.appendChar(code);
      } else if (code == 10 || code == 13 || code == 9) {
        flushUnicode();
        output.append(if (code == 9) "\\X09\\" else if (code == 10) "\\X0A\\" else "\\X0D\\");
      } else {
        final hex = std.text.Format.hex(code, 4).toUpperCase();
        unicode.append(hex);
      }
    }
    flushUnicode();
    output.append("'");
    return output.toString();
  }

  /** A compressed IFC GUID from `key`: the first 128 bits of its SHA-256, as 22 base-64 digits. */
  public static function ifcGuid(key:String):String {
    final digest = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(key));
    final alphabet = Alphabet.utf8Bytes();
    final result = StringBuilder();
    for (character in 0...22) {
      var value = 0;
      for (bit in 0...6) {
        final sourceBit = character * 6 + bit - 4;
        value = value << 1;
        if (sourceBit >= 0 && sourceBit < 128) {
          final byteVal = digest.get(sourceBit >> 3);
          value = value | ((byteVal >> (7 - (sourceBit & 7))) & 1);
        }
      }
      result.appendChar(alphabet.get(value));
    }
    return result.toString();
  }

  public static function validIfcGuid(value:String):Bool {
    final bytes = value.utf8Bytes();
    if (bytes.length != 22) return false;
    final first = bytes.get(0);
    if (first < 48 || first > 51) return false;
    for (i in 1...22) {
      final c = bytes.get(i);
      final ok = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;
      if (!ok) return false;
    }
    return true;
  }

  public static function timestampToUnix(value:String):String {
    final pattern = regex("^(\\d{4})-(\\d{2})-(\\d{2})T(\\d{2}):(\\d{2}):(\\d{2})$");
    final matched = pattern.find(value);
    if (matched == null) throw BimError("IFC timestamp must use YYYY-MM-DDTHH:MM:SS");
    function parseGroup(index:Int):Null<Int> {
      final group = matched.group(index);
      return group == null ? null : (switch Int.parse(group.trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
    }
    final year = parseGroup(1);
    final month = parseGroup(2);
    final day = parseGroup(3);
    final hour = parseGroup(4);
    final minute = parseGroup(5);
    final second = parseGroup(6);
    if (year == null || month == null || day == null || hour == null
      || minute == null || second == null || year < 1 || month < 1 || month > 12 || day < 1
      || day > daysInMonth(year, month) || hour > 23 || minute > 59 || second > 59) {
      throw BimError("IFC timestamp contains an invalid calendar date or time");
    }

    // Convert the validated Gregorian date to Unix seconds without local-timezone APIs.
    final adjustedYear:Float = year - (month <= 2 ? 1 : 0);
    final era = Math.floor(adjustedYear / 400);
    final yearOfEra = adjustedYear - era * 400;
    final shiftedMonth = month + (month > 2 ? -3 : 9);
    final dayOfYear = Math.floor((153 * shiftedMonth + 2) / 5) + day - 1;
    final dayOfEra = yearOfEra * 365 + Math.floor(yearOfEra / 4) - Math.floor(yearOfEra / 100) + dayOfYear;
    final daysSinceEpoch = era * 146097 + dayOfEra - 719468;
    final secondsSinceEpoch = daysSinceEpoch * 86400 + hour * 3600 + minute * 60 + second;
    return integerString(secondsSinceEpoch);
  }

  public static inline function toMeters(mm:Float):Float return mm * LengthScale;

  // Keep the tessellation's sub-micron weld precision in the STEP text.
  public static function meshCoordinate(mm:Float):String return real(Math.ffloor(mm * 1e6 + 0.5) / 1e9);

  public static function real(value:Float):String {
    if (!Math.isFinite(value)) throw BimError("IFC numeric value must be finite");
    var result = '$value';
    if (!result.contains(".") && !result.contains("e") && !result.contains("E")) result += ".";
    return result.replace("e", "E").replace("e+", "E+");
  }

  public static function idList(values:Array<Int>):String return "(" + [for (value in values) "#" + value].join(",")
    + ")";

  public static function idSet(values:Array<Int>):String {
    final unique:Array<String> = [];
    final seen = Map<Int, Bool>();
    for (value in values) {
      if (!seen.exists(value)) {
        seen.set(value, true);
        unique.push("#" + value);
      }
    }
    return "(" + unique.join(",") + ")";
  }

  public static function sortedKeys<T>(map:Map<String, T>):Array<String> {
    final keys = [for (key in map.keys()) key];
    std.Comparison.sort(keys);
    return keys;
  }

  public static function afterLastDot(value:String):String return value.splitOnceLast(".")?.after ?? value;

  static function regex(source:String):std.regex.Regex return switch std.regex.Regex.compile(source) {
    case Ok(compiled): compiled;
    case Err(error): throw BimError('Invalid pattern "$source": $error');
  };

  static function daysInMonth(year:Int, month:Int):Int {
    return switch month {
      case 4, 6, 9, 11: 30;
      case 2: (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 29 : 28;
      default: 31;
    };
  }

  static function integerString(value:Float):String {
    if (!Math.isFinite(value) || value != Math.floor(value)) {
      throw BimError("IFC timestamp cannot be represented as whole seconds");
    }
    final negative = value < 0;
    var remaining = Math.abs(value);
    var result = "";
    do {
      final quotient = Math.floor(remaining / 10);
      final digit = (remaining - quotient * 10).toInt();
      result = '$digit' + result;
      remaining = quotient;
    } while (remaining >= 1);
    return negative ? "-" + result : result;
  }
}
