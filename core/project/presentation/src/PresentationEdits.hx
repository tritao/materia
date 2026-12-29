package materia.project.presentation;

import materia.presentation.PresentationCodec;
import materia.presentation.StepMotions;

import std.wire.WireFailure;
import std.wire.JsonWire;
import materia.assembly.AssemblyDefinition;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;

/** Only authored entries are persisted; generated entries are regenerated on every load. */
@:wire typedef AuthoredPresentation = {
  @:id(1) var schemaVersion:Int;
  @:id(2) var definition:String;
  @:id(3) var views:Array<PresentationView>;
  @:id(4) var explode:Array<ExplodeOffset>;
  @:id(5) var procedures:Array<Procedure>;
}
class PresentationEdits {
  public static function empty(definition:String):AuthoredPresentation return {
    schemaVersion: 1,
    definition: definition,
    views: [],
    explode: [],
    procedures: []
  };
  public static function decode(text:String):AuthoredPresentation {
    final value:AuthoredPresentation = switch JsonWire.decode<AuthoredPresentation>(text) {
      case Ok(value): value;
      case Err(error): throw WireFailure(error);
    };
    if (value.schemaVersion != 1 || value.views == null
      || value.explode == null || value.procedures == null) {
      throw "Unsupported or incomplete authored presentation";
    }
    for (view in value.views) {
      if (!(switch (view.source) {
        case Authored: true;
        default: false;
      })) {
        throw "Saved presentation view must be Authored";
      }
    }
    for (offset in value.explode) {
      if (!(switch (offset.source) {
        case Authored: true;
        default: false;
      })) {
        throw "Saved explode offset must be Authored";
      }
    }
    for (procedure in value.procedures) {
      if (!(switch (procedure.source) {
        case Authored: true;
        default: false;
      })) {
        throw "Saved procedure must be Authored";
      }
      for (step in procedure.steps) {
        for (member in StepMotions.members(step.action)) {
          if (!(switch (member.motion.evidence) {
            case Illustrative: true;
            default: false;
          })) {
            throw "Authored motions must be Illustrative";
          }
        }
      }
    }
    return value;
  }
  public static function encode(value:AuthoredPresentation):String {
    final text = JsonWire.encode(value);
    decode(text);
    return text;
  }
  public static function merge(definition:AssemblyDefinition,
      generated:Null<AssemblyPresentation>,
      authored:Null<AuthoredPresentation>):AssemblyPresentation {
    final base = generated ?? Presentations.assembled(definition);
    var views = base.views.copy();
    var explode = base.explode.copy();
    var procedures = base.procedures.copy();
    if (authored != null) {
      if (authored.definition != definition.id) throw "Authored presentation belongs to another assembly";
      decode(encode(authored));
      views = views.concat(authored.views);
      for (offset in authored.explode) {
        explode = [for (item in explode) if (item.select.occurrence != offset.select.occurrence
          || item.select.subtree != offset.select.subtree) item];
        explode.push(offset);
      }
      procedures = procedures.concat(authored.procedures);
    }
    final result:AssemblyPresentation = {
      schemaVersion: base.schemaVersion,
      definition: base.definition,
      defaultView: base.defaultView,
      views: views,
      explode: explode,
      procedures: procedures
    };
    PresentationCodec.validate(definition, result);
    return result;
  }
}
