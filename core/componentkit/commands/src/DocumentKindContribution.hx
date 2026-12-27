package componentkit.commands;

import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.json.JsonValue;

/** Outcome of checking an open document standalone or validating it as an overlay attached to an assembly. */
struct DocumentKindCheckResult {
  public final kind:String;
  public final valid:Bool;
  public final summary:Null<JsonValue>;
  public final errors:Array<String>;
}

/**
 * Unified headless contract for an open HXON document kind (e.g. `"machining-job"`, `"site"`,
 * `"device-layout"`, `"policy"`). Contributed through `MateriaExtension.documentKinds()` and
 * discovered uniformly by the CLI, project variant checks/inspection, and editor document openers
 * without parallel hardcoded dispatch branches.
 */
interface DocumentKindContribution {
  /** Canonical open document kind identifier matching `document { kind = "..." }` in `.project.hxon`. */
  function kind():String;

  /** True when `path` uses a filename suffix owned by this document kind (e.g. `.job.hxon`). */
  function matchesPath(path:String):Bool;

  /** True when an HXON document whose single root block is `rootKind` belongs to this document kind. */
  function matchesRoot(rootKind:String):Bool;

  /** Standalone headless validation of `source` (syntax, structure, and domain invariants). */
  function check(path:Null<String>, source:String):Result<DocumentKindCheckResult, String>;

  /** Structured JSON inspection summary of `source`. */
  function inspect(path:Null<String>, source:String):Result<JsonValue, String>;

  /**
   * Validate this document as a project attachment bound to an evaluated ADR-006 root assembly
   * (verifying referenced ports, occurrences, kinematic joints, and working envelope).
   * Defaults to standalone `check` when no assembly-specific bindings apply.
   */
  function validateAttachment(path:Null<String>, source:String,
      _assembly:EvaluatedAssembly):Result<DocumentKindCheckResult, String> {
    return check(path, source);
  }
}
