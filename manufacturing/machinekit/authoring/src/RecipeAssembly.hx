package machinekit.authoring;

import cadkit.parametric.Document;
import cadkit.parametric.PlacementFrames;
import componentkit.ComponentContract;
import componentkit.ComponentDiagnostic;
import machinekit.assembly.AssemblyValidation;
import machinekit.assembly.MachineAssembly;
import machinekit.document.MachineAssemblyDocuments;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.document.Block;
import std.expression.Evaluator;
import std.expression.Value;

/** Translate authored constraints into MachineKit's native assembly graph.
    A root can have a construction pose. A child is driven by its mate alone. */
class RecipeAssembly {
  internal static function build(source:RecipeDocument, model:Evaluator):MachineAssembly {
    final blocks = source.document.roots[0].children;
    final poses = new Map<String, AssemblyFrame>();
    final assembly = new MachineAssembly();
    function resolve(block:Block, key:String):Value
      return switch model.resolve(ComponentContract.path(block) + "." + key) {
        case Ok(value): value;
        case Err(error): throw new Exception('Could not resolve $key of #${block.id}: $error');
      };
    function text(block:Block,
        key:String):String return switch resolve(block, key) {
          case Text(value): value;
          default: throw new Exception("Expected text for " + key);
        };
    function number(block:Block,
        key:String):Float return switch resolve(block, key) {
          case Number(value, _): value;
          default: throw new Exception("Expected quantity for " + key);
        };
    function member(block:Block, key:String):String {
      final id = text(block, key);
      final target = source.document.byId(id);
      if (target == null || !source.binding.isMember(target.kind)) throw new RecipeFailure("assembly.member",
        block.id ?? "", "Unknown member #" + id);
      return id;
    }
    for (block in blocks) if (block.kind == "placement") {
      final id = member(block, "member");
      if (poses.exists(id)) throw new RecipeFailure("assembly.placement", block.id ?? "",
        "Duplicate placement for #" + id);
      final translation = AssemblyFrames.translation(number(block, "x"), number(block, "y"), number(block, "z"));
      final rotation = AssemblyFrames.axisMotion("revolute", new AssemblyVector(0, 0, 1),
        number(block, "yaw") * Math.PI / 180);
      poses.set(id, AssemblyFrames.compose(translation, rotation));
    }
    for (block in blocks) if (source.binding.isMember(block.kind)) {
      final id = block.id ?? throw new Exception("Missing member ID");
      assembly.addComponent(id, source.createComponent(id), poses.get(id));
    }
    final driven = new Map<String, Bool>();
    for (block in blocks) if (block.kind == "fixedMate") {
      final child = member(block, "child");
      final id = block.id ?? throw new Exception("Missing mate ID");
      if (poses.exists(child) || driven.exists(child))
        throw new RecipeFailure("assembly.driver", id, "Conflicting constraints on #" + child);
      driven.set(child, true);
      final parent = member(block, "parent");
      try {
        assembly.addMate(id, "fixed", parent, text(block, "parentConnector"), child, text(block, "childConnector"));
      } catch (error:Exception) {
        throw new RecipeFailure("assembly.mate", id, error.message);
      }
    }
    return assembly;
  }

  internal static function validate(validation:AssemblyValidation, assembly:MachineAssembly,
      issues:Null<Array<ComponentDiagnostic>>):Result<Void, String> {
    final errors:Array<String> = [];
    for (item in validation.check(assembly).items) {
      final diagnostic = new ComponentDiagnostic(item.code, item.subject, item.message,
        item.severity == Warning ? Warning : Error);
      if (issues != null) issues.push(diagnostic);
      if (diagnostic.severity == Error) errors.push(diagnostic.describe());
    }
    return errors.length == 0 ? Ok() : Err(errors.join("\n"));
  }

  internal static function write(cad:Document, assembly:MachineAssembly):Void {
    final solved = assembly.solvedPoses();
    MachineAssemblyDocuments.defineAssembly(cad, assembly);
    // Publish solved placements together, with one dependency traversal.
    final transaction = cad.beginTransaction();
    try {
      cad.batchInvalidations(() -> {
        for (element in cad.allElements()) if (element.kind == "instance") {
          final property = element.property(RecipeDocument.occurrenceProperty)
            ?? throw new Exception("Missing member identity");
          final id = cast(property.value, String);
          final pose = solved.get(id) ?? throw new Exception("Missing pose for #" + id);
          element.setPlacement(PlacementFrames.fromAssemblyFrame(pose));
        }
      });
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
    transaction.commit();
  }
}
