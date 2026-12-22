package materia.assembly;

import std.wire.WireError;

/** Typed decode and validation failures returned by `AssemblyDefinitionCodec.try*`. */
enum AssemblyDefinitionError {
  UnsupportedVersion(found:Int, expected:Int);
  CorruptWire(error:WireError);
  ValidationFailed(message:String);
}

/** Human-readable formatting helpers for `AssemblyDefinitionError`. */
class AssemblyDefinitionErrors {
  public static function format(error:AssemblyDefinitionError):String return switch error {
    case UnsupportedVersion(found, expected):
      'schema v$found is unsupported; expected v$expected';
    case CorruptWire(wireError):
      'Assembly wire data is invalid: $wireError';
    case ValidationFailed(message): message;
  };
}
