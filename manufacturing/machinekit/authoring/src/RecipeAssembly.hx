package machinekit.authoring;

import cadkit.parametric.Definition;
import cadkit.parametric.DefinitionOutput;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.PlacementFrames;
import cadkit.parametric.TypedProperty;
import componentkit.ComponentContract;
import componentkit.ComponentDiagnostic;
import machinekit.assembly.AssemblyValidation;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PairAllowances;
import machinekit.authoring.CoaxialMate.Insertion;
import machinekit.document.MachineAssemblyDocuments;
import materia.assembly.AssemblyFrames;
import std.document.Block;
import std.expression.Evaluator;
import std.expression.Value;

/** Translate authored constraints into MachineKit's native assembly graph.
    Linked parts can combine independent constraints on different world axes. */
class RecipeAssembly {
  internal final attachments:Array<RigidPlacement> = [];
  internal final fixed:Array<{id:String, parent:String, child:String}> = [];
  internal final mates:Array<FaceMate> = [];
  internal final coaxial:Array<CoaxialMate> = [];
  internal final prismatic:Array<PrismaticJoint> = [];
  internal final patterns:Array<OccurrencePattern> = [];
  internal final revolute:Array<RevoluteJoint> = [];
  var drivers:Array<AxisDriver> = [];
  var machine:Null<MachineAssembly>;
  internal final linked:Array<NestedAssembly.LinkedLeaf> = [];

  function new() {}

  internal static function build(source:RecipeDocument, model:Evaluator):RecipeAssembly {
    final blocks = source.document.roots[0].children;
    final result = new RecipeAssembly();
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
      if (target != null && (target.kind == "linkedPart" || target.kind == NestedAssembly.KIND)) {
        if (block.kind == "placement") return id;
        throw new RecipeFailure("assembly.mate", id, "Linked parts and assemblies support placement only: #" + id);
      }
      if (target == null || !source.binding.isMember(target.kind)) {
        throw new RecipeFailure("assembly.member",
          block.id ?? "", "Unknown member #" + id);
      }
      return id;
    }
    function active(relation:String, id:String):Void if (LinkedPartSuppression.suppressed(source, id))
      throw new RecipeFailure("assembly.suppressed", relation,
      'Mate #$relation needs suppressed part #$id. Restore the part or release the mate.');
    final placed = RigidPlacement.collect(source.document, model, text, block -> member(block, "member"),
      (block, id) -> new RecipeFailure("assembly.placement", block.id ?? "", "Duplicate placement for #" + id));
    final poses = placed.poses;
    final attached = new Map<String, Bool>();
    for (link in placed.links) {
      result.attachments.push(link);
      result.fixed.push({id: link.id, parent: link.parent, child: link.child});
      attached.set(link.child, true);
    }
    for (block in blocks) {
      if (source.binding.isMember(block.kind)) {
        final id = block.id ?? throw new Exception("Missing member ID");
        final assembly = result.machine ?? new MachineAssembly();
        result.machine = assembly;
        assembly.addComponent(id, source.createComponent(id), poses.get(id));
      }
    }
    final nested = new NestedAssembly(source);
    for (block in blocks) {
      if (block.kind == "linkedPart" || block.kind == NestedAssembly.KIND) {
        final id = block.id ?? throw new Exception("Missing linked occurrence ID");
        final key = text(block, "document");
        final pose = poses.get(id) ?? AssemblyFrames.identity();
        if (block.kind == NestedAssembly.KIND) {
          nested.expand(id, block.labels[0], key, pose, result.linked);
          continue;
        }
        final part = source.binding.partSources.get(key)
          ?? throw new RecipeFailure("assembly.part", id, "Unknown project part #" + key);
        if (LinkedPartSuppression.read(model, block)) continue;
        result.linked.push({
          id: id,
          label: block.labels[0],
          key: key,
          text: part,
          pose: pose
        });
      }
    }
    // Links always yield occurrences unless suppressed, and an assembly without any cannot be published.
    if (source.hasLinkedParts() && result.linked.length == 0 && result.machine == null) {
      throw new RecipeFailure("assembly.empty", "",
        "Every part of the assembly is suppressed. Keep at least one part active.");
    }
    for (block in blocks) {
      if (block.kind == "faceMate") {
        final id = block.id ?? throw new Exception("Missing face mate ID");
        final parent = text(block, "parent"),
          child = text(block, "child"),
          axis = text(block, "axis"),
          side = text(block, "side");
        final gap = number(block, "gap");
        final target = source.document.byId(parent);
        if (target == null || (target.kind != "linkedPart" && !source.binding.isMember(target.kind))
          || source.document.byId(child)?.kind != "linkedPart" || (switch axis {
            case "x" | "y" | "z": false;
            default: true;
          })
            || (switch side {
          case "min" | "max": false;
          default: true;
        }) || !Math.isFinite(gap) || gap < 0) {
          throw new RecipeFailure("assembly.face", id, "Invalid face mate members, direction or gap");
        }
        active(id, parent);
        active(id, child);
        if (source.placement(child)?.field(axis) != null)
          throw new RecipeFailure("directed.driver", id, 'Placement already drives #$child.$axis');
        result.mates.push(new FaceMate(id, parent, child, axis, side == "max" ? 1 : -1, gap));
      }
    }
    for (mate in result.mates) result.drivers.push(mate.driver());
    for (block in blocks) {
      if (block.kind == "coaxialMate") {
        final id = block.id ?? throw new Exception("Missing coaxial mate ID");
        final parent = text(block, "parent"), child = text(block, "child"), axis = text(block, "axis");
        final owner = source.document.byId(parent);
        if (owner == null || (owner.kind != "linkedPart" && !source.binding.isMember(owner.kind))
          || source.document.byId(child)?.kind != "linkedPart" || (switch axis {
            case "x" | "y" | "z": false;
            default: true;
          })) {
          throw new RecipeFailure("assembly.axis", id, "Invalid coaxial mate members or direction");
        }
        active(id, parent);
        active(id, child);
        final twist:Null<Float> = block.field("twist") == null ? null : number(block, "twist");
        if (twist != null && !Math.isFinite(twist))
          throw new RecipeFailure("assembly.twist", id, "Twist must be finite");
        final offset:Null<Float> = block.field("offset") == null ? null : number(block, "offset");
        if (offset != null && !Math.isFinite(offset)) {
          throw new RecipeFailure("assembly.offset", id,
            "Offset must be finite");
        }
        final insertion = new Insertion(id, text(block, "entrySide"), text(block, "parentEnd"),
          text(block, "childEnd"));
        final mate = new CoaxialMate(id, parent, child, axis, text(block, "parentFace"), text(block, "childFace"),
          twist,
          offset, insertion);
        result.coaxial.push(mate);
        for (driver in mate.drivers()) {
          if (source.placement(child)?.field(driver.axis) != null)
            throw new RecipeFailure("directed.driver", id, 'Placement already drives #$child.${driver.axis}');
          result.drivers.push(driver);
        }
      }
    }
    for (driver in result.drivers) {
      if (attached.exists(driver.child) || attached.exists(driver.parent))
        throw new RecipeFailure("directed.driver", driver.id, "Detach the linked part before using it in a mate");
    }
    result.drivers = AxisDriver.ordered(result.drivers);
    for (block in blocks) {
      if (block.kind == "prismaticJoint") {
        final id = block.id ?? throw new Exception("Missing joint ID");
        final key = text(block, "mate");
        final mate = result.coaxial.find(candidate -> candidate.id == key);
        if (mate == null) {
          throw new RecipeFailure("assembly.joint", id,
            'Prismatic joint #$id needs concentric mate #$key. Remove the joint in HXON first.');
        }
        if (result.prismatic.exists(other -> other.mate.child == mate.child))
          throw new RecipeFailure("assembly.joint", id, '#${mate.child} already has a prismatic joint');
        final refusal = PrismaticJoint.refusal(mate, result.mates, result.coaxial);
        if (refusal != null) throw new RecipeFailure("assembly.joint", id, 'Prismatic joint #$id: $refusal');
        final position = number(block, "position");
        if (!Math.isFinite(position)) throw new RecipeFailure("assembly.joint", id, "Position must be finite");
        final limits = JointControls.limits(block, id, position, "mm", field -> number(block, field));
        result.prismatic.push(new PrismaticJoint(id, mate, position, limits.lower, limits.upper));
      }
    }
    for (block in blocks) {
      if (block.kind == "revoluteJoint") {
        final id = block.id ?? throw new Exception("Missing joint ID");
        final key = text(block, "mate");
        final mate = result.coaxial.find(candidate -> candidate.id == key);
        if (mate == null) {
          throw new RecipeFailure("assembly.joint", id,
            'Revolute joint #$id needs concentric mate #$key. Remove the joint in HXON first.');
        }
        if (result.revolute.exists(other -> other.mate.child == mate.child))
          throw new RecipeFailure("assembly.joint", id, '#${mate.child} already has a revolute joint');
        final refusal = RevoluteJoint.refusal(mate, result.mates, result.coaxial);
        if (refusal != null) throw new RecipeFailure("assembly.joint", id, 'Revolute joint #$id: $refusal');
        final angle = number(block, "angle");
        if (!Math.isFinite(angle)) throw new RecipeFailure("assembly.joint", id, "Angle must be finite");
        final limits = JointControls.limits(block, id, angle, "deg", field -> number(block, field));
        result.revolute.push(new RevoluteJoint(id, mate, angle, limits.lower, limits.upper));
      }
    }
    // Copies join the linked parts after every authored one. Nothing can name their generated IDs.
    for (block in blocks) {
      if (OccurrencePattern.isPattern(block.kind)) {
        final pattern = OccurrencePattern.read(block, model);
        if (LinkedPartSuppression.suppressed(source, pattern.seed)) {
          throw new RecipeFailure("assembly.suppressed", pattern.id,
            'Pattern #${pattern.id} needs suppressed seed #${pattern.seed}. Restore the part or remove the pattern.');
        }
        final seed = result.linked.find(part -> part.id == pattern.seed);
        if (seed == null || pattern.seed.contains("/")) {
          throw new RecipeFailure("assembly.pattern", pattern.id,
            'Pattern #${pattern.id}: seed #${pattern.seed} is not a linked part');
        }
        if (pattern.space != "seed"
          && OccurrencePattern.requiresSeedSpace(pattern.seed, attached.exists(pattern.seed), result.prismatic,
          result.revolute)) {
          throw new RecipeFailure("assembly.pattern", pattern.id,
            'Pattern #${pattern.id}: use seed space to follow moving part #${pattern.seed}');
        }
        result.patterns.push(pattern);
        if (pattern.space == "seed") {
          for (slot in pattern.slots) {
            final path = pattern.path(slot);
            result.attachments.push(new RigidPlacement("pattern/" + path, pattern.seed, path,
              pattern.pose(slot, AssemblyFrames.identity())));
          }
        }
        for (slot in pattern.slots) {
          result.linked.push({
            id: pattern.path(slot),
            label: block.labels[0] + " " + slot,
            key: seed.key,
            text: seed.text,
            pose: pattern.pose(slot, seed.pose)
          });
        }
      }
    }
    final driven = new Map<String, Bool>();
    for (block in blocks) {
      if (block.kind == "fixedMate") {
        final child = member(block, "child");
        final id = block.id ?? throw new Exception("Missing mate ID");
        if (poses.exists(child) || driven.exists(child))
          throw new RecipeFailure("assembly.driver", id, "Conflicting constraints on #" + child);
        driven.set(child, true);
        final parent = member(block, "parent");
        try {
          result.requireMachine().addMate(id, "fixed", parent, text(block, "parentConnector"), child,
            text(block, "childConnector"));
          result.fixed.push({id: id, parent: parent, child: child});
        } catch (error:Exception) {
          throw new RecipeFailure("assembly.mate", id, error.message);
        }
      }
    }
    return result;
  }

  internal function requireMachine():MachineAssembly
    return machine ?? throw new Exception("Expected a generated assembly member");

  internal function publish(source:RecipeDocument, cad:Document):AssemblyView {
    final generated = machine;
    return AssemblyView.publish(source, this, cad, generated?.definition(),
      generated == null ? null : PairAllowances.ofAssembly(generated).volume);
  }

  internal function validate(validation:AssemblyValidation,
      issues:Null<Array<ComponentDiagnostic>>):Result<Void, String> {
    if (linked.length > 0 && machine == null) return Ok();
    final errors:Array<String> = [];
    for (item in validation.check(machine ?? new MachineAssembly()).items) {
      final diagnostic = new ComponentDiagnostic(item.code, item.subject, item.message,
        item.severity == Warning ? Warning : Error);
      issues?.push(diagnostic);
      if (diagnostic.severity == Error) errors.push(diagnostic.describe());
    }
    return errors.length == 0 ? Ok() : Err(errors.join("\n"));
  }

  static function definePart(cad:Document, key:String, text:String):Definition {
    final part = switch DocumentHxon.parse(text) {
      case Ok(value): value;
      case Err(reason): throw new RecipeFailure("assembly.part", key, 'Part #$key: $reason');
    };
    defer part.close();
    final graph = part.document;
    if (graph.metresPerUnit != cad.metresPerUnit)
      throw new RecipeFailure("assembly.part", key, 'Part #$key must use millimetres');
    final outputs = [new DefinitionOutput("body", DefinitionOutput.Geometry)];
    return cad.createSubgraphDefinition("Part #" + key, graph, [], outputs, [],
      ["body" => graph.outputFeature().id.toInt()]);
  }

  internal static function write(cad:Document, projection:RecipeAssembly):Void {
    final generated = projection.machine;
    if (generated != null) writeMachine(cad, generated);
    final definitions = new Map<String, Definition>();
    for (part in projection.linked) {
      var definition = definitions.get(part.key);
      if (definition == null) {
        definition = definePart(cad, part.key, part.text);
        definitions.set(part.key, definition);
      }
      final instance = cad.createInstance(part.label, definition, PlacementFrames.fromAssemblyFrame(part.pose));
      instance.setProperty(TypedProperty.text(RecipeDocument.occurrenceProperty, part.id));
    }
    AxisDriver.solve(cad, projection.drivers, projection.coaxial, projection.prismatic,
      projection.revolute);
    placeFollowers(cad, projection);
  }

  /** Mates and joints have solved their parents. Apply rigid chains before world patterns. */
  static function placeFollowers(cad:Document, projection:RecipeAssembly):Void {
    if (projection.attachments.length == 0 && projection.patterns.length == 0) return;
    final instances = new Map<String, cadkit.parametric.InstanceElement>();
    for (element in cad.allElements()) {
      if (element is cadkit.parametric.InstanceElement) {
        final key = element.property(RecipeDocument.occurrenceProperty);
        if (key != null) instances.set(key.value.asString(), element);
      }
    }
    function instance(id:String):cadkit.parametric.InstanceElement return instances.get(id)
      ?? throw new Exception("Missing linked occurrence #" + id);
    for (link in projection.attachments) {
      instance(link.child)
        .setPlacement(instance(link.parent).localPlacement.compose(PlacementFrames.fromAssemblyFrame(link.local)));
    }
    for (pattern in projection.patterns) {
      if (pattern.space == "world") {
        final from = PlacementFrames.toAssemblyFrame(instance(pattern.seed).localPlacement);
        for (slot in pattern.slots) {
          instance(pattern.path(slot))
            .setPlacement(PlacementFrames.fromAssemblyFrame(pattern.pose(slot, from)));
        }
      }
    }
  }

  static function writeMachine(cad:Document, assembly:MachineAssembly):Void {
    final solved = assembly.solvedPoses();
    MachineAssemblyDocuments.defineAssembly(cad, assembly);
    // Publish solved placements together, with one dependency traversal.
    final transaction = cad.beginTransaction();
    try {
      cad.batchInvalidations(() -> {
        for (element in cad.allElements()) {
          if (element.kind == "instance") {
            final property = element.property(RecipeDocument.occurrenceProperty)
              ?? throw new Exception("Missing member identity");
            final id = property.value.asString();
            final pose = solved.get(id) ?? throw new Exception("Missing pose for #" + id);
            element.setPlacement(PlacementFrames.fromAssemblyFrame(pose));
          }
        }
      });
    } catch (error:Exception) {
      transaction.cancel();
      throw error;
    }
    transaction.commit();
  }
}
