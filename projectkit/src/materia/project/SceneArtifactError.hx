package materia.project;

import std.wire.WireError;

/** Typed decode failures returned by `SceneArtifact.tryDecode` and `SceneArtifact.tryDecodeView`. */
enum SceneArtifactError {
  InvalidHeader(message:String);
  UnsupportedVersion(found:Int, expected:Int);
  SizeLimitExceeded(section:String, limit:Int);
  CorruptWire(section:String, error:WireError);
  MalformedData(message:String);
  ValidationFailed(message:String);
}

/** Human-readable formatting helpers for `SceneArtifactError`. */
class SceneArtifactErrors {
  public static function format(error:SceneArtifactError):String return switch error {
    case InvalidHeader(message): message;
    case UnsupportedVersion(found, expected):
      'schema v$found is unsupported; expected v$expected; rebuild the scene artifact from its project source';
    case SizeLimitExceeded(section, limit):
      'Scene artifact $section exceeds $limit bytes';
    case CorruptWire(section, wireError):
      'Scene artifact $section wire data is invalid: $wireError';
    case MalformedData(message): message;
    case ValidationFailed(message): message;
  };
}
