package cnckit.parse;


import std.text.StringBuilder;
import std.text.Utf8Bytes;
import toolpathkit.path.Provenance;
import cnckit.CncDiagnostic;
import cnckit.CncDiagnostic.CncSeverity;
import cnckit.CncDialect;

/**
  Numeric words and both LinuxCNC comment forms, with line recovery. The printer dialect keeps
  comments as data, reads string words (`A"name"`), takes the rest of an M117/M118 line as a
  message, ignores line numbers and checksums, and reads Klipper extended commands.
**/
class CncLexer {
  public static function parse(source:String, ?dialect:CncDialect = LinuxCnc):CncParseResult {
    var printer = dialect == Printer;
    var blocks:Array<CncBlock> = [];
    var diagnostics:Array<CncDiagnostic> = [];
    var lines = source.split("\n");
    for (index in 0...lines.length) {
      var line = lines[index];
      if (line.trim() == "%") continue;
      try {
        var block = printer ? lexPrinterLine(line, index + 1) : lexLine(line, index + 1);
        var slash = line.find("/");
        if (slash != null) {
          var beforeSlash = line.slice(line.startIndex(), slash);
          if (beforeSlash.trim() == "") diagnostics.push(new CncDiagnostic(Warning,
            "CNC_BLOCK_DELETE_IGNORED",
            new Provenance(index + 1, beforeSlash.byteLength() + 1, 1),
            "block-delete marker ignored; block executed"));
        }
        if (block.words.length > 0 || block.command != null || block.comments.length > 0) blocks.push(block);
      } catch (error:CncDiagnostic) {
        diagnostics.push(error);
      }
    }
    return new CncParseResult(blocks, diagnostics);
  }

  public static function lexLine(line:String, lineNumber:Int):CncBlock {
    var words:Array<CncWord> = [];
    var bytes = line.utf8Bytes(), len = bytes.length;
    var index = 0;
    while (index < len && (bytes.get(index) == " ".code || bytes.get(index) == "\t".code)) index++;
    if (index < len && bytes.get(index) == "/".code) index++;
    while (index < len) {
      var code = bytes.get(index);
      if (code == ";".code) break;
      if (code == "(".code) {
        var close = findByte(bytes, ")".code, index + 1);
        if (close < 0) fail(lineNumber, index + 1, 1, "unclosed comment");
        index = close + 1;
        continue;
      }
      if (code == " ".code || code == "\t".code || code == "\r".code) {
        index++;
        continue;
      }
      if (!isLetter(code)) {
        var at = bytes.textIndex(index);
        fail(lineNumber, index + 1, 1, 'unexpected character "${line.slice(at, line.indexAfter(at))}"');
      }
      var letter = String.fromCharCode(code).toUpperCase(), column = index + 1;
      index++;
      var start = index, digits = 0, dots = 0;
      if (index < len && (bytes.get(index) == "+".code || bytes.get(index) == "-".code)) index++;
      while (index < len) {
        var currentCode = bytes.get(index);
        if (currentCode >= 48 && currentCode <= 57) {
          digits++;
          index++;
        } else if (currentCode == ".".code) {
          dots++;
          index++;
        } else break;
      }
      if (digits == 0 || dots > 1) fail(lineNumber, column, index - column + 1, 'invalid $letter number');
      var number = Float.parse(line.slice(bytes.textIndex(start), bytes.textIndex(index)).trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(number)) fail(lineNumber, column, index - column + 1, 'non-finite $letter number');
      words.push(new CncWord(letter, number, new Provenance(lineNumber, column, index - column + 1)));
    }
    return new CncBlock(words, new Provenance(lineNumber, 1, len));
  }

  /** A printer line: words, then comments and extended commands as data. */
  public static function lexPrinterLine(line:String, lineNumber:Int):CncBlock {
    var words:Array<CncWord> = [];
    var comments:Array<CncComment> = [];
    var bytes = line.utf8Bytes(), len = bytes.length;
    var index = 0;
    while (index < len && (bytes.get(index) == " ".code || bytes.get(index) == "\t".code)) index++;
    // A Klipper extended command: a name of two or more letters or underscores, then KEY=value arguments.
    if (index + 1 < len && isLetter(bytes.get(index)) && isNameStart(bytes.get(index + 1))) {
      var end = index;
      while (end < len && isNameChar(bytes.get(end))) end++;
      var command = line.slice(bytes.textIndex(index), bytes.textIndex(end)).toUpperCase();
      var semicolon = findByte(bytes, ";".code, end);
      var body = semicolon < 0
        ? line.slice(bytes.textIndex(end))
        : line.slice(bytes.textIndex(end), bytes.textIndex(semicolon));
      if (semicolon >= 0) comments.push(new CncComment(line.slice(bytes.textIndex(semicolon + 1)).trim(),
        new Provenance(lineNumber, semicolon + 1, len - semicolon)));
      var arguments = new Map<String, String>();
      for (token in splitArguments(body)) {
        var equals = token.find("=");
        if (equals == null || equals.equals(token.startIndex())) {
          fail(lineNumber,
            index + 1,
            len - index,
            'extended command $command argument "$token" is not KEY=value');
          continue;
        }
        arguments.set(token.slice(token.startIndex(), equals).toUpperCase(),
          unquote(token.slice(token.indexAfter(equals))));
      }
      return new CncBlock([], new Provenance(lineNumber, 1, len), comments, command, arguments);
    }
    while (index < len) {
      var code = bytes.get(index);
      if (code == ";".code) {
        comments.push(new CncComment(line.slice(bytes.textIndex(index + 1)).trim(),
          new Provenance(lineNumber, index + 1, len - index)));
        break;
      }
      if (code == "*".code) break; // checksum
      if (code == "(".code) {
        var close = findByte(bytes, ")".code, index + 1);
        if (close < 0) fail(lineNumber, index + 1, 1, "unclosed comment");
        comments.push(new CncComment(line.slice(bytes.textIndex(index + 1), bytes.textIndex(close)).trim(),
          new Provenance(lineNumber, index + 1, close - index + 1)));
        index = close + 1;
        continue;
      }
      if (code == " ".code || code == "\t".code || code == "\r".code) {
        index++;
        continue;
      }
      if (!isLetter(code)) {
        var at = bytes.textIndex(index);
        fail(lineNumber, index + 1, 1, 'unexpected character "${line.slice(at, line.indexAfter(at))}"');
      }
      var letter = String.fromCharCode(code).toUpperCase(), column = index + 1;
      index++;
      if (index < len && bytes.get(index) == '"'.code) {
        var close = findByte(bytes, '"'.code, index + 1);
        if (close < 0) fail(lineNumber, column, len - column + 1, 'unclosed $letter string');
        words.push(new CncWord(letter,
          0.0,
          new Provenance(lineNumber, column, close - column + 1),
          line.slice(bytes.textIndex(index + 1), bytes.textIndex(close))));
        index = close + 1;
        continue;
      }
      var start = index, digits = 0, dots = 0;
      if (index < len && (bytes.get(index) == "+".code || bytes.get(index) == "-".code)) index++;
      while (index < len) {
        var currentCode = bytes.get(index);
        if (currentCode >= 48 && currentCode <= 57) {
          digits++;
          index++;
        } else if (currentCode == ".".code) {
          dots++;
          index++;
        } else break;
      }
      if (digits == 0 || dots > 1) fail(lineNumber, column, index - column + 1, 'invalid $letter number');
      var number = Float.parse(line.slice(bytes.textIndex(start), bytes.textIndex(index)).trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(number)) fail(lineNumber, column, index - column + 1, 'non-finite $letter number');
      var word = new CncWord(letter, number, new Provenance(lineNumber, column, index - column + 1));
      words.push(word);
      // The rest of a display message is text, not words.
      if (letter == "M" && (number == 117 || number == 118)) {
        var message = line.slice(bytes.textIndex(index)).trim();
        if (message != "") comments.push(new CncComment(message,
          new Provenance(lineNumber, index + 1, len - index)));
        break;
      }
    }
    // Line numbers only order a host's stream.
    var kept = [for (word in words) if (word.letter != "N") word];
    return new CncBlock(kept, new Provenance(lineNumber, 1, len), comments);
  }

  static function findByte(bytes:Utf8Bytes, target:Int, from:Int):Int {
    for (i in from...bytes.length) if (bytes.get(i) == target) return i;
    return -1;
  }

  static function isLetter(code:Int):Bool return (code >= 65 && code <= 90) || (code >= 97 && code <= 122);
  static function isNameStart(code:Int):Bool return isLetter(code) || code == 95;
  static function isNameChar(code:Int):Bool return isNameStart(code) || (code >= 48 && code <= 57);

  /** Whitespace-separated arguments, where a quoted value or a bracketed list may hold spaces. */
  static function splitArguments(body:String):Array<String> {
    var tokens:Array<String> = [], current = new StringBuilder(), quote = 0, depth = 0, any = false;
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
        current = new StringBuilder();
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
    var bytes = value.utf8Bytes();
    if (bytes.length >= 2 && (bytes.get(0) == '"'.code
      || bytes.get(0) == "'".code)
      && bytes.get(bytes.length - 1) == bytes.get(0)) return value.slice(bytes.textIndex(1),
      bytes.textIndex(bytes.length - 1));
    return value;
  }

  static function fail(line:Int, column:Int, length:Int, message:String):Void throw new CncDiagnostic(Error,
    "CNC_LEX",
    new Provenance(line, column, length),
    message);
}
