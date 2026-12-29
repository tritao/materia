package materia.bim;

import std.bytes.Bytes;
import std.bytes.BytesBuffer;

/** Parsed ISO 10303-21 STEP parameter value. */
enum IfcStepValue {
  NullVal;
  Derived;
  Integer(value:Int64);
  Real(value:Float);
  Str(value:String);
  EnumVal(name:String);
  BoolVal(value:Bool);
  UnknownLogical;
  Ref(id:Int);
  List(items:Array<IfcStepValue>);
  Typed(typeName:String, value:IfcStepValue);
}

/** Single entity instance `#id = TYPENAME(args...);` from a STEP DATA section. */
struct IfcStepEntity {
  public final id:Int;
  public final typeName:String;
  public final args:Array<IfcStepValue>;
}

/** Single entry `TYPENAME(args...);` from a STEP HEADER section. */
struct IfcHeaderEntry {
  public final typeName:String;
  public final args:Array<IfcStepValue>;
}

/** Result of parsing an ISO 10303-21 STEP Physical File. */
struct IfcParsedStep {
  public final hasHeader:Bool;
  public final headers:Array<IfcHeaderEntry>;
  public final entities:Array<IfcStepEntity>;
}

/** Pure-data, Wasm-safe ISO 10303-21 STEP Physical File (SPF) parser. */
internal class IfcStepParser {
  final bytes:Bytes;
  final len:Int;
  var pos:Int = 0;

  function new(source:String) {
    this.bytes = Bytes.ofString(source);
    this.len = this.bytes.length;
  }

  public static function parse(source:String):Result<IfcParsedStep, BimError> {
    try {
      return Ok(IfcStepParser(source).parseDocument());
    } catch (error:BimError) {
      return Err(error);
    }
  }

  function parseDocument():IfcParsedStep {
    skipTrivia();
    if (!matchKeyword("ISO-10303-21")) {
      throw fail("Expected 'ISO-10303-21' preamble");
    }
    expectByte(";".code, "Expected ';' after ISO-10303-21");

    var hasHeader = false;
    final headers:Array<IfcHeaderEntry> = [];
    skipTrivia();
    if (matchKeyword("HEADER")) {
      hasHeader = true;
      expectByte(";".code, "Expected ';' after HEADER");
      while (true) {
        skipTrivia();
        if (pos >= len) throw fail("Unterminated HEADER section; expected ENDSEC");
        if (matchKeyword("ENDSEC")) {
          expectByte(";".code, "Expected ';' after HEADER ENDSEC");
          break;
        }
        final entryName = readIdentifier().toUpperCase();
        skipTrivia();
        final entryArgs = readArgList();
        skipTrivia();
        expectByte(";".code, "Expected ';' after header entry " + entryName);
        headers.push(IfcHeaderEntry(entryName, entryArgs));
      }
    }

    skipTrivia();
    if (!matchKeyword("DATA")) {
      throw fail("Expected 'DATA' section");
    }
    skipTrivia();
    if (pos < len && bytes.get(pos) == "(".code) {
      _ = readArgList();
      skipTrivia();
    }
    expectByte(";".code, "Expected ';' after DATA");

    final entities:Array<IfcStepEntity> = [];
    while (true) {
      skipTrivia();
      if (pos >= len) throw fail("Unterminated DATA section; expected ENDSEC");
      if (matchKeyword("ENDSEC")) {
        expectByte(";".code, "Expected ';' after DATA ENDSEC");
        break;
      }
      if (bytes.get(pos) != "#".code) {
        throw fail("Expected entity reference '#id' or 'ENDSEC;' in DATA section");
      }
      final id = readPositiveRefId();
      skipTrivia();
      expectByte("=".code, "Expected '=' after #" + id);
      skipTrivia();
      final typeName = readIdentifier().toUpperCase();
      skipTrivia();
      final args = readArgList();
      skipTrivia();
      expectByte(";".code, "Expected ';' after entity #" + id);
      entities.push(IfcStepEntity(id, typeName, args));
    }

    skipTrivia();
    if (!matchKeyword("END-ISO-10303-21")) {
      throw fail("Expected 'END-ISO-10303-21' trailer");
    }
    expectByte(";".code, "Expected ';' after END-ISO-10303-21");
    skipTrivia();
    if (pos < len) {
      throw fail("Unexpected trailing content after END-ISO-10303-21;");
    }

    return IfcParsedStep(hasHeader, headers, entities);
  }

  function readArgList():Array<IfcStepValue> {
    expectByte("(".code, "Expected '('");
    final items:Array<IfcStepValue> = [];
    skipTrivia();
    if (pos < len && bytes.get(pos) == ")".code) {
      pos++;
      return items;
    }
    while (true) {
      skipTrivia();
      items.push(readValue());
      skipTrivia();
      if (pos >= len) throw fail("Unterminated argument list; expected ')'");
      final c = bytes.get(pos);
      if (c == ",".code) {
        pos++;
      } else if (c == ")".code) {
        pos++;
        return items;
      } else {
        throw fail("Expected ',' or ')' in argument list");
      }
    }
  }

  function readValue():IfcStepValue {
    if (pos >= len) throw fail("Unexpected end of input while reading STEP value");
    final c = bytes.get(pos);
    if (c == "$".code) {
      pos++;
      return NullVal;
    }
    if (c == "*".code) {
      pos++;
      return Derived;
    }
    if (c == "'".code) {
      return Str(readString());
    }
    if (c == "#".code) {
      return Ref(readPositiveRefId());
    }
    if (c == "(".code) {
      return List(readArgList());
    }
    if (c == ".".code) {
      return readDotValue();
    }
    if (c == "+".code || c == "-".code || isDigit(c)) {
      return readNumber();
    }
    if (isIdentStart(c)) {
      final typeName = readIdentifier().toUpperCase();
      skipTrivia();
      if (pos >= len || bytes.get(pos) != "(".code) {
        throw fail("Expected '(' after typed value " + typeName);
      }
      final innerArgs = readArgList();
      final inner = innerArgs.length == 1 ? innerArgs[0] : List(innerArgs);
      return Typed(typeName, inner);
    }
    throw fail("Unexpected character in STEP value");
  }

  function readString():String {
    pos++; // opening quote
    final out = BytesBuffer();
    var chunkStart = pos;
    while (pos < len) {
      final c = bytes.get(pos);
      if (c == "'".code) {
        if (pos + 1 < len && bytes.get(pos + 1) == "'".code) {
          if (pos > chunkStart) out.addBytes(bytes, chunkStart, pos - chunkStart);
          out.addByte("'".code);
          pos += 2;
          chunkStart = pos;
        } else {
          if (pos > chunkStart) out.addBytes(bytes, chunkStart, pos - chunkStart);
          pos++;
          return out.getBytes().toString();
        }
      } else if (c == "\\".code) {
        if (pos > chunkStart) out.addBytes(bytes, chunkStart, pos - chunkStart);
        readEscape(out);
        chunkStart = pos;
      } else {
        pos++;
      }
    }
    throw fail("Unterminated STEP string literal");
  }

  function readEscape(out:BytesBuffer):Void {
    pos++; // backslash
    if (pos >= len) throw fail("Unterminated escape sequence in STEP string");
    final next = bytes.get(pos);
    if (next == "\\".code) {
      out.addByte("\\".code);
      pos++;
      return;
    }
    if (next == "X".code || next == "x".code) {
      if (pos + 1 < len && bytes.get(pos + 1) == "\\".code) {
        // Standard \X\HH
        pos += 2;
        final code = readHexDigits(2);
        appendUtf8(out, code);
        return;
      }
      if (pos + 2 < len && bytes.get(pos + 1) == "2".code && bytes.get(pos + 2) == "\\".code) {
        // Standard \X2\HHHH...\X0\
        pos += 3;
        readX2Sequence(out);
        return;
      }
      if (pos + 2 < len && bytes.get(pos + 1) == "4".code && bytes.get(pos + 2) == "\\".code) {
        // Standard \X4\HHHHHHHH...\X0\
        pos += 3;
        readX4Sequence(out);
        return;
      }
      if (pos + 3 < len && isHexDigit(bytes.get(pos + 1)) && isHexDigit(bytes.get(pos + 2))
        && bytes.get(pos + 3) == "\\".code) {
        // Shorthand \X09\, \X0A\, \X0D\ emitted by IfcStepWriter.
        pos++;
        final code = readHexDigits(2);
        pos++; // closing backslash
        appendUtf8(out, code);
        return;
      }
    }
    if (next == "S".code && pos + 2 < len && bytes.get(pos + 1) == "\\".code) {
      pos += 2;
      final ch = bytes.get(pos++);
      appendUtf8(out, (ch & 0x7F) + 0x80);
      return;
    }
    if (next == "P".code && pos + 3 < len && bytes.get(pos + 2) == "\\".code) {
      // ISO 10303-21 alphabet switch directive \PA\ .. \PI\
      pos += 3;
      return;
    }
    out.addByte("\\".code);
  }

  function readX2Sequence(out:BytesBuffer):Void {
    while (pos < len) {
      if (matchesEndX0()) return;
      final high = readHexDigits(4);
      if (high >= 0xD800 && high <= 0xDBFF) {
        if (pos + 4 <= len && !isAtEndX0()) {
          final low = readHexDigits(4);
          if (low >= 0xDC00 && low <= 0xDFFF) {
            final cp = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00);
            appendUtf8(out, cp);
            continue;
          }
          throw fail("Invalid UTF-16 low surrogate in \\X2\\ escape");
        }
        throw fail("Missing UTF-16 low surrogate in \\X2\\ escape");
      }
      if (high >= 0xDC00 && high <= 0xDFFF) {
        throw fail("Unexpected UTF-16 low surrogate in \\X2\\ escape");
      }
      appendUtf8(out, high);
    }
    throw fail("Unterminated \\X2\\ escape sequence; expected \\X0\\");
  }

  function readX4Sequence(out:BytesBuffer):Void {
    while (pos < len) {
      if (matchesEndX0()) return;
      final cp = readHexDigits(8);
      if (cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)) {
        throw fail("Invalid Unicode code point in \\X4\\ escape");
      }
      appendUtf8(out, cp);
    }
    throw fail("Unterminated \\X4\\ escape sequence; expected \\X0\\");
  }

  function isAtEndX0():Bool
    return pos + 3 < len && bytes.get(pos) == "\\".code
      && (bytes.get(pos + 1) == "X".code || bytes.get(pos + 1) == "x".code)
      && bytes.get(pos + 2) == "0".code && bytes.get(pos + 3) == "\\".code;

  function matchesEndX0():Bool {
    if (isAtEndX0()) {
      pos += 4;
      return true;
    }
    return false;
  }

  function readHexDigits(count:Int):Int {
    if (pos + count > len) throw fail("Truncated hex escape in STEP string");
    var acc = 0;
    for (_ in 0...count) {
      final d = hexValue(bytes.get(pos++));
      if (d < 0) throw fail("Invalid hex digit in STEP string escape");
      acc = (acc << 4) | d;
    }
    return acc;
  }

  function readDotValue():IfcStepValue {
    pos++; // leading '.'
    final start = pos;
    while (pos < len && bytes.get(pos) != ".".code) {
      final c = bytes.get(pos);
      if (!isIdentPart(c)) throw fail("Invalid character inside STEP enum/boolean literal");
      pos++;
    }
    if (pos >= len) throw fail("Unterminated STEP enum/boolean literal");
    final text = bytes.sub(start, pos - start).toString().toUpperCase();
    pos++; // trailing '.'
    return switch text {
      case "T": BoolVal(true);
      case "F": BoolVal(false);
      case "U": UnknownLogical;
      case "": throw fail("Empty STEP enum literal '..'");
      default: EnumVal(text);
    };
  }

  function readNumber():IfcStepValue {
    final start = pos;
    var isReal = false;
    if (bytes.get(pos) == "+".code || bytes.get(pos) == "-".code) pos++;
    final digitsStart = pos;
    while (pos < len && isDigit(bytes.get(pos))) pos++;
    if (pos == digitsStart) throw fail("Expected digit in STEP number");
    if (pos < len && bytes.get(pos) == ".".code) {
      isReal = true;
      pos++;
      while (pos < len && isDigit(bytes.get(pos))) pos++;
    }
    if (pos < len && (bytes.get(pos) == "E".code || bytes.get(pos) == "e".code)) {
      isReal = true;
      pos++;
      if (pos < len && (bytes.get(pos) == "+".code || bytes.get(pos) == "-".code)) pos++;
      final expStart = pos;
      while (pos < len && isDigit(bytes.get(pos))) pos++;
      if (pos == expStart) throw fail("Expected exponent digits in STEP number");
    }
    final text = bytes.sub(start, pos - start).toString();
    if (isReal) {
      return switch Float.parse(text) {
        case Ok(v): Real(v);
        case Err(_): throw fail("Invalid STEP real literal: " + text);
      };
    }
    final normalized = text.startsWith("+") ? text.removePrefix("+") : text;
    return switch Int64.parse(normalized) {
      case Ok(v): Integer(v);
      case Err(_): switch Float.parse(text) {
          case Ok(fv): Real(fv);
          case Err(_): throw fail("Invalid STEP integer literal: " + text);
        };
    };
  }

  function readPositiveRefId():Int {
    pos++; // '#'
    final start = pos;
    while (pos < len && isDigit(bytes.get(pos))) pos++;
    if (pos == start) throw fail("Expected digits after '#'");
    final text = bytes.sub(start, pos - start).toString();
    return switch Int.parse(text) {
      case Ok(v):
        if (v <= 0) throw fail("STEP entity ID must be positive: #" + text);
        v;
      case Err(_): throw fail("Invalid STEP entity ID: #" + text);
    };
  }

  function readIdentifier():String {
    if (pos >= len || !isIdentStart(bytes.get(pos))) {
      throw fail("Expected STEP identifier");
    }
    final start = pos;
    pos++;
    while (pos < len && isIdentPart(bytes.get(pos))) pos++;
    return bytes.sub(start, pos - start).toString();
  }

  function matchKeyword(keyword:String):Bool {
    final kwBytes = Bytes.ofString(keyword);
    final kwLen = kwBytes.length;
    if (pos + kwLen > len) return false;
    for (i in 0...kwLen) {
      final a = toUpperAscii(bytes.get(pos + i));
      final b = toUpperAscii(kwBytes.get(i));
      if (a != b) return false;
    }
    // Ensure keyword is not just a prefix of a longer identifier.
    if (pos + kwLen < len && isIdentPart(bytes.get(pos + kwLen))) return false;
    pos += kwLen;
    return true;
  }

  function expectByte(expected:Int, message:String):Void {
    if (pos >= len || bytes.get(pos) != expected) throw fail(message);
    pos++;
  }

  function skipTrivia():Void {
    while (pos < len) {
      final c = bytes.get(pos);
      if (c == " ".code || c == "\t".code || c == "\n".code || c == "\r".code) {
        pos++;
      } else if (c == "/".code && pos + 1 < len && bytes.get(pos + 1) == "*".code) {
        pos += 2;
        var closed = false;
        while (pos + 1 < len) {
          if (bytes.get(pos) == "*".code && bytes.get(pos + 1) == "/".code) {
            pos += 2;
            closed = true;
            break;
          }
          pos++;
        }
        if (!closed) throw fail("Unterminated STEP block comment '/*'");
      } else {
        break;
      }
    }
  }

  function fail(message:String):BimError {
    var line = 1;
    var col = 1;
    var i = 0;
    final limit = pos < len ? pos : len;
    while (i < limit) {
      if (bytes.get(i) == "\n".code) {
        line++;
        col = 1;
      } else {
        col++;
      }
      i++;
    }
    return BimError('STEP parse error at $line:$col: $message');
  }

  static function appendUtf8(out:BytesBuffer, code:Int):Void {
    if (code < 0) return;
    if (code < 0x80) {
      out.addByte(code);
    } else if (code < 0x800) {
      out.addByte(0xC0 | (code >> 6));
      out.addByte(0x80 | (code & 0x3F));
    } else if (code < 0x10000) {
      out.addByte(0xE0 | (code >> 12));
      out.addByte(0x80 | ((code >> 6) & 0x3F));
      out.addByte(0x80 | (code & 0x3F));
    } else if (code <= 0x10FFFF) {
      out.addByte(0xF0 | (code >> 18));
      out.addByte(0x80 | ((code >> 12) & 0x3F));
      out.addByte(0x80 | ((code >> 6) & 0x3F));
      out.addByte(0x80 | (code & 0x3F));
    }
  }

  static inline function isDigit(c:Int):Bool return c >= 48 && c <= 57;

  static inline function isIdentStart(c:Int):Bool
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;

  static inline function isIdentPart(c:Int):Bool
    return isIdentStart(c) || isDigit(c);

  static inline function isHexDigit(c:Int):Bool return hexValue(c) >= 0;

  static inline function toUpperAscii(c:Int):Int
    return (c >= 97 && c <= 122) ? (c - 32) : c;

  static function hexValue(c:Int):Int {
    if (c >= 48 && c <= 57) return c - 48;
    if (c >= 65 && c <= 70) return c - 55;
    if (c >= 97 && c <= 102) return c - 87;
    return -1;
  }
}
