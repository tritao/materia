package materia.cnc.parse;

import std.text.StringBuilder;
import std.text.Utf8Bytes;
import materia.toolpath.path.Provenance;
import materia.cnc.CncDiagnostic;
import materia.cnc.CncDiagnostic.CncSeverity;
import materia.cnc.CncDialect;

/**
  Numeric words and both LinuxCNC comment forms, with line recovery. The printer dialect keeps
  comments as data, reads string words (`A"name"`), takes the rest of an M117/M118 line as a
  message, ignores line numbers and checksums, and reads Klipper extended commands.
 **/
class CncLexer {
  public static function parse(source:String, dialect:CncDialect = LinuxCnc):CncParseResult {
    final printer = dialect == Printer;
    final blocks:Array<CncBlock> = [];
    final diagnostics:Array<CncDiagnostic> = [];
    final lines = source.split("\n");
    for (index in 0...lines.length) {
      final line = lines[index];
      if (line.trim() == "%") continue;
      try {
        final block = printer ? lexPrinterLine(line, index + 1) : lexLine(line, index + 1);
        final slash = line.splitOnce("/");
        if (slash != null && slash.before.trim() == "") {
          diagnostics.push(CncDiagnostic(Warning,
            "CNC_BLOCK_DELETE_IGNORED",
            Provenance(index + 1, slash.before.byteLength() + 1, 1),
            "block-delete marker ignored; block executed"));
        }
        if (block.words.length > 0 || block.command != null || block.comments.length > 0) blocks.push(block);
      } catch (error:CncDiagnostic) {
        diagnostics.push(error);
      }
    }
    return CncParseResult(blocks, diagnostics);
  }

  public static function lexLine(line:String, lineNumber:Int):CncBlock {
    final words:Array<CncWord> = [];
    final bytes = line.utf8Bytes();
    final len = bytes.length;
    var index = 0;
    while (index < len && (bytes.get(index) == " ".code || bytes.get(index) == "\t".code)) index++;
    if (index < len && bytes.get(index) == "/".code) index++;
    while (index < len) {
      final code = bytes.get(index);
      if (code == ";".code) break;
      if (code == "(".code) {
        final close = findByte(bytes, ")".code, index + 1);
        if (close < 0) fail(lineNumber, index + 1, 1, "unclosed comment");
        index = close + 1;
        continue;
      }
      if (code == " ".code || code == "\t".code || code == "\r".code) {
        index++;
        continue;
      }
      if (!isLetter(code)) {
        final at = bytes.textIndex(index);
        fail(lineNumber, index + 1, 1, 'unexpected character "${line.slice(at, line.indexAfter(at))}"');
      }
      final letter = String.fromCharCode(code).toUpperCase();
      final column = index + 1;
      index++;
      final start = index;
      var digits = 0;
      var dots = 0;
      if (index < len && (bytes.get(index) == "+".code || bytes.get(index) == "-".code)) index++;
      while (index < len) {
        final currentCode = bytes.get(index);
        if (currentCode >= 48 && currentCode <= 57) {
          digits++;
          index++;
        } else if (currentCode == ".".code) {
          dots++;
          index++;
        } else {
          break;
        }
      }
      if (digits == 0 || dots > 1) fail(lineNumber, column, index - column + 1, 'invalid $letter number');
      final number = Float.parse(line.slice(bytes.textIndex(start), bytes.textIndex(index)).trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(number)) fail(lineNumber, column, index - column + 1, 'non-finite $letter number');
      words.push(CncWord(letter, number, Provenance(lineNumber, column, index - column + 1)));
    }
    return CncBlock(words, Provenance(lineNumber, 1, len));
  }

  /** A printer line: words, then comments and extended commands as data. */
  public static function lexPrinterLine(line:String, lineNumber:Int):CncBlock {
    final words:Array<CncWord> = [];
    final comments:Array<CncComment> = [];
    final bytes = line.utf8Bytes();
    final len = bytes.length;
    var index = 0;
    while (index < len && (bytes.get(index) == " ".code || bytes.get(index) == "\t".code)) index++;
    // A Klipper extended command: a name of two or more letters or underscores, then KEY=value arguments.
    if (index + 1 < len && isLetter(bytes.get(index)) && isNameStart(bytes.get(index + 1))) {
      var end = index;
      while (end < len && isNameChar(bytes.get(end))) end++;
      final command = line.slice(bytes.textIndex(index), bytes.textIndex(end)).toUpperCase();
      final semicolon = findByte(bytes, ";".code, end);
      final body = semicolon < 0
        ? line.slice(bytes.textIndex(end))
        : line.slice(bytes.textIndex(end), bytes.textIndex(semicolon));
      if (semicolon >= 0) {
        comments.push(CncComment(line.slice(bytes.textIndex(semicolon + 1)).trim(),
          Provenance(lineNumber, semicolon + 1, len - semicolon)));
      }
      final arguments = Map<String, String>();
      for (token in splitArguments(body)) {
        final pair = token.splitOnce("=");
        if (pair == null || pair.before == "") {
          fail(lineNumber,
            index + 1,
            len - index,
            'extended command $command argument "$token" is not KEY=value');
          continue;
        }
        arguments.set(pair.before.toUpperCase(), unquote(pair.after));
      }
      return CncBlock([], Provenance(lineNumber, 1, len), comments, command, arguments);
    }
    while (index < len) {
      final code = bytes.get(index);
      if (code == ";".code) {
        comments.push(CncComment(line.slice(bytes.textIndex(index + 1)).trim(),
          Provenance(lineNumber, index + 1, len - index)));
        break;
      }
      if (code == "*".code) break; // checksum
      if (code == "(".code) {
        final close = findByte(bytes, ")".code, index + 1);
        if (close < 0) fail(lineNumber, index + 1, 1, "unclosed comment");
        comments.push(CncComment(line.slice(bytes.textIndex(index + 1), bytes.textIndex(close)).trim(),
          Provenance(lineNumber, index + 1, close - index + 1)));
        index = close + 1;
        continue;
      }
      if (code == " ".code || code == "\t".code || code == "\r".code) {
        index++;
        continue;
      }
      if (!isLetter(code)) {
        final at = bytes.textIndex(index);
        fail(lineNumber, index + 1, 1, 'unexpected character "${line.slice(at, line.indexAfter(at))}"');
      }
      final letter = String.fromCharCode(code).toUpperCase();
      final column = index + 1;
      index++;
      if (index < len && bytes.get(index) == '"'.code) {
        final close = findByte(bytes, '"'.code, index + 1);
        if (close < 0) fail(lineNumber, column, len - column + 1, 'unclosed $letter string');
        words.push(CncWord(letter,
          0.0,
          Provenance(lineNumber, column, close - column + 1),
          line.slice(bytes.textIndex(index + 1), bytes.textIndex(close))));
        index = close + 1;
        continue;
      }
      final start = index;
      var digits = 0;
      var dots = 0;
      if (index < len && (bytes.get(index) == "+".code || bytes.get(index) == "-".code)) index++;
      while (index < len) {
        final currentCode = bytes.get(index);
        if (currentCode >= 48 && currentCode <= 57) {
          digits++;
          index++;
        } else if (currentCode == ".".code) {
          dots++;
          index++;
        } else {
          break;
        }
      }
      if (digits == 0 || dots > 1) fail(lineNumber, column, index - column + 1, 'invalid $letter number');
      final number = Float.parse(line.slice(bytes.textIndex(start), bytes.textIndex(index)).trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(number)) fail(lineNumber, column, index - column + 1, 'non-finite $letter number');
      final word = CncWord(letter, number, Provenance(lineNumber, column, index - column + 1));
      words.push(word);
      // The rest of a display message is text, not words.
      if (letter == "M" && (number == 117 || number == 118)) {
        final message = line.slice(bytes.textIndex(index)).trim();
        if (message != "") {
          comments.push(CncComment(message,
            Provenance(lineNumber, index + 1, len - index)));
        }
        break;
      }
    }
    // Line numbers only order a host's stream.
    final kept = [for (word in words) if (word.letter != "N") word];
    return CncBlock(kept, Provenance(lineNumber, 1, len), comments);
  }

  static function findByte(bytes:Utf8Bytes, target:Int, from:Int):Int {
    for (i in from...bytes.length) {
      if (bytes.get(i) == target) return i;
    }
    return -1;
  }

  static function isLetter(code:Int):Bool return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
  static function isNameStart(code:Int):Bool return isLetter(code) || code == 95;
  static function isNameChar(code:Int):Bool return isNameStart(code) || (code >= 48 && code <= 57);

  /** Whitespace-separated arguments, where a quoted value or a bracketed list may hold spaces. */
  static function splitArguments(body:String):Array<String> {
    final tokens:Array<String> = [];
    var current = StringBuilder();
    var quote = 0;
    var depth = 0;
    var any = false;
    for (code in body.codePoints()) {
      if (quote != 0) {
        current.appendChar(code);
        if (code == quote) quote = 0;
        continue;
      }
      if (code == '"'.code || code == "'".code) {
        quote = code;
        current.appendChar(code);
        any = true;
        continue;
      }
      if (code == "[".code) depth++;
      if (code == "]".code) depth--;
      if ((code == " ".code || code == "\t".code || code == "\r".code) && depth <= 0) {
        if (any) tokens.push(current.toString());
        current = StringBuilder();
        any = false;
        continue;
      }
      current.appendChar(code);
      any = true;
    }
    if (any) tokens.push(current.toString());
    return tokens;
  }

  static function unquote(value:String):String {
    final bytes = value.utf8Bytes();
    if (bytes.length >= 2 && (bytes.get(0) == '"'.code
      || bytes.get(0) == "'".code)
      && bytes.get(bytes.length - 1) == bytes.get(0)) {
      return value.slice(bytes.textIndex(1),
        bytes.textIndex(bytes.length - 1));
    }
    return value;
  }

  static function fail(line:Int, column:Int, length:Int, message:String):Void throw CncDiagnostic(Error,
    "CNC_LEX",
    Provenance(line, column, length),
    message);
}
