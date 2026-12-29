package materia.project.presentation;

import materia.presentation.PresentationCodec;

import std.wire.WireFailure;
import std.wire.JsonWire;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.project.presentation.PresentationEvaluator;
import materia.project.presentation.PresentationEvaluator.PresentationCursor;
import materia.project.presentation.PresentationEvaluator.PresentationFrame;

/** Immutable validated presentation snapshot. Publish a new instance when authoring changes. */
class CompiledPresentation {
  /** Read-only after publication, including nested records. */
  public final definition:AssemblyDefinition;
  public final record:AssemblyPresentation;

  public function new(definition:AssemblyDefinition, record:AssemblyPresentation) {
    this.definition = AssemblyDefinitionFlattener.flatten(definition);
    this.record = switch JsonWire.decode<AssemblyPresentation>(JsonWire.encode(record)) {
      case Ok(copied): copied;
      case Err(error): throw WireFailure(error);
    };
    PresentationCodec.validate(this.definition, this.record);
  }

  public function evaluate(solved:Map<String, AssemblyFrame>, cursor:PresentationCursor,
      fingerprint:String, playing:Bool = false):PresentationFrame
    return PresentationEvaluator.evaluateValidated(definition, solved, record, cursor, fingerprint, playing);
}
