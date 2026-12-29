package materia.cad.parametric;

/** Typed failure returned by `DocumentCodec.tryDecode` and `DocumentCodec.tryDecodeBytes`. */
enum DocumentCodecError {
  InvalidJson(reason:String);
  UnsupportedFormat(format:String);
  UnsupportedVersion(version:Int, expected:Int);
  InvalidStructure(reason:String);
  RecomputeFailed(error:RecomputeError);
  Cancelled(error:EvaluationCancelled);
}

/** Human-readable formatting helpers for `DocumentCodecError`. */
class DocumentCodecErrors {
  public static function format(error:DocumentCodecError):String return switch error {
    case InvalidJson(reason): 'invalid document JSON: $reason';
    case UnsupportedFormat(format): 'unsupported document format: $format';
    case UnsupportedVersion(version, expected): 'schema v$version is unsupported; expected v$expected';
    case InvalidStructure(reason): reason;
    case RecomputeFailed(cause): cause.message;
    case Cancelled(cause): cause.message;
  };
}
