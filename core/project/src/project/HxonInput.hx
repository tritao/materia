package materia.project;

import std.fs.Files;
import std.fs.Path;

/** Failure reasons returned by `HxonInput` when resolving mutually-exclusive `{ path? | source? }` inputs. */
enum HxonInputError {
  MissingInput;
  AmbiguousInput;
  ReadFailed(path:String, reason:String);
}

/** Validated choice between a filesystem `path` and inline `source` text. */
enum HxonInputChoice {
  FromPath(path:String);
  FromSource(source:String);
}

/**
 * Shared `{ path? | source? }` input validation and file-loading helper used across every
 * Materia command handler (`cad.*`, `project.*`, `arch.*`, `aec.*`) so CLI, MCP, and app
 * report consistent validation errors and path normalization.
 */
class HxonInput {
  /** Validate that exactly one of `path` or `source` is non-empty. */
  public static function choose(path:Null<String>, source:Null<String>):Result<HxonInputChoice, HxonInputError> {
    final hasPath = path != null && path.trim() != "";
    final hasSource = source != null && source.trim() != "";
    if (hasPath && hasSource) return Err(AmbiguousInput);
    if (hasPath) return Ok(FromPath(path ?? ""));
    if (hasSource) return Ok(FromSource(source ?? ""));
    return Err(MissingInput);
  }

  /** Validate that at most one of `path` or `source` is non-empty (`Ok(null)` when both are omitted). */
  public static function chooseOptional(path:Null<String>,
      source:Null<String>):Result<Null<HxonInputChoice>, HxonInputError> {
    final hasPath = path != null && path.trim() != "";
    final hasSource = source != null && source.trim() != "";
    if (hasPath && hasSource) return Err(AmbiguousInput);
    if (hasPath) return Ok(FromPath(path ?? ""));
    if (hasSource) return Ok(FromSource(source ?? ""));
    return Ok(null);
  }

  /** Resolve a required `{ path? | source? }` pair into HXON source text, reading from disk when `path` is given. */
  public static function resolveText(path:Null<String>, source:Null<String>):Result<String, HxonInputError> {
    return switch choose(path, source) {
      case Ok(FromPath(p)):
        switch Files.readText(p) {
          case Ok(content): Ok(content);
          case Err(e): Err(ReadFailed(p, '$e'));
        };
      case Ok(FromSource(text)):
        Ok(text);
      case Err(error):
        Err(error);
    };
  }

  /** Resolve an optional `{ path? | source? }` pair into HXON source text (`Ok(null)` when both are omitted). */
  public static function resolveOptionalText(path:Null<String>,
      source:Null<String>):Result<Null<String>, HxonInputError> {
    return switch chooseOptional(path, source) {
      case Ok(null):
        Ok(null);
      case Ok(FromPath(p)):
        switch Files.readText(p) {
          case Ok(content): Ok(content);
          case Err(e): Err(ReadFailed(p, '$e'));
        };
      case Ok(FromSource(text)):
        Ok(text);
      case Err(error):
        Err(error);
    };
  }

  /** Normalize a relative path against the current working directory. */
  public static function absolutePath(path:String):String {
    final file = Path.of(path);
    return (file.isAbsolute() ? file : Files.workingDirectory().join(file)).toString();
  }

  /** Human-readable error description for an `HxonInputError`. */
  public static function describeError(error:HxonInputError):String return switch error {
    case MissingInput: 'Provide either "path" or "source"';
    case AmbiguousInput: 'Provide either "path" or "source", not both';
    case ReadFailed(path, reason): 'Cannot read "$path": $reason';
  };
}
