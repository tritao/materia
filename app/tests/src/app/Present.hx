package app;

import std.SourceLocation;

/** Unwraps a value a test requires, failing with the test's source position when it is missing. */
class Present {
  public static function of<T>(value:Null<T>, ?position:SourceLocation):T {
    if (value == null)
      throw 'Expected a value at ${position == null ? "an unknown position" : position.fileName + ":" + position.lineNumber}';
    return value;
  }
}
