package materia.project;

import std.regex.Regex;

/** Regular expressions written in the source, where a pattern that does not compile is a bug. */
class Patterns {
  /** `pattern` compiled; throws, naming it, when its syntax is wrong. */
  public static function compile(pattern:String):Regex return switch Regex.compile(pattern) {
    case Ok(regex): regex;
    case Err(error): throw new Exception('Invalid pattern "$pattern": $error');
  };
}
