package machinekit.authoring;

import cadkit.modeling.AssemblyState;
import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PlacementFrames;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyConnector;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** A directed source relation that evaluated part of a placement. It is not an editable constraint of the view. */
typedef DirectedPlacement = {
  /** Source block ID of the `faceMate` or `coaxialMate`. */
  var relation:String;
  /** Occurrence ID the relation measures from. */
  var parent:String;
  /** World coordinates the relation drives. */
  var axes:Array<String>;
  /** Whether the relation also evaluates orientation. */
  var orientation:Bool;
}

typedef AssemblyViewOccurrence = {
  /** Occurrence path within its source document: an authored ID, or a generated path under one. */
  var path:String;
  /** ID of the occurrence in the published definition and of its CAD instance. */
  var occurrenceId:String;
  /** Source location and labels, detached from the editable document tree. */
  var source:{id:String, kind:String, start:Int, labels:Array<String>};
  /** Referenced project part, or null for a generated component. */
  var part:Null<String>;
  /** Empty when no directed rule evaluated this placement. */
  var directed:Array<DirectedPlacement>;
}

/**
 * A read-only evaluation of one recipe assembly as ProjectKit data. A part with an explicit
 * prismatic or revolute joint hangs from its parent. Other linked parts are roots whose solved frames are root poses of the transient state. Their directed relations stay in the
 * HXON source, so this snapshot is not a lossless structural assembly: do not save or export it,
 * or simulate the linked roots as if they were unconstrained.
 */
class AssemblyView {
  final quantities:Map<String, Int> = [];
  final byPath:Map<String, AssemblyViewOccurrence>;
  /** Engagement rules between generated components. Null without any. */
  final allowances:Null<(String, String) -> Null<Float>>;

  function new(final structure:AssemblyDefinition, final configuration:AssemblyStateRecord,
      final entries:Array<AssemblyViewOccurrence>,
      allowances:Null<(String, String) -> Null<Float>>, public final relations:AssemblyRelations) {
    this.allowances = allowances;
    byPath = [for (entry in entries) entry.path => entry];
    for (entry in entries) {
      final part = entry.part;
      if (part != null) quantities.set(part, (quantities.get(part) ?? 0) + 1);
    }
  }

  /** A fresh copy: changes by a consumer never reach this view. */
  public function definition():AssemblyDefinition
    return AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(structure));

  /** A fresh copy of the evaluated configuration. */
  public function state():AssemblyStateRecord return AssemblyDefinitionCodec.decodeState(structure,
    AssemblyDefinitionCodec.encodeState(structure, configuration));

  /** Active occurrences of a linked project part across all paths. These are separate from purchases. */
  public function partQuantity(documentId:String):Int return quantities.get(documentId) ?? 0;

  /** In authored order: generated components, then linked parts. */
  public function occurrences():Array<AssemblyViewOccurrence> return [for (entry in entries) copy(entry)];

  /**
   * The volume (mm³) two generated components may share because the recipe's machine says they engage, or null.
   * Linked parts declare no engagement, so a pair with one always answers null.
   */
  public function engagementAllowance(a:String, b:String):Null<Float> return allowances == null ? null : allowances(a,
    b);

  public function occurrence(path:String):AssemblyViewOccurrence {
    return copy(byPath.get(path) ?? throw Exception("Unknown occurrence path " + path));
  }

  static function copy(entry:AssemblyViewOccurrence):AssemblyViewOccurrence return {
    path: entry.path,
    occurrenceId: entry.occurrenceId,
    source: {
      id: entry.source.id,
      kind: entry.source.kind,
      start: entry.source.start,
      labels: entry.source.labels.copy()
    },
    part: entry.part,
    directed: [for (rule in entry.directed) {
      relation: rule.relation,
      parent: rule.parent,
      axes: rule.axes.copy(),
      orientation: rule.orientation
    }]
  };

  /** Put authored limits on a published joint. The default must lie inside them. */
  static function bound(joint:KinematicJoint, value:Float, lower:Null<Float>, upper:Null<Float>,
      scale:Float):KinematicJoint {
    if (lower == null && upper == null) return joint;
    return joint with {
      limits: joint.limits with {
        lower: lower == null ? null : lower * scale,
        upper: upper == null ? null : upper * scale
      },
      defaultValue: value
    };
  }

  /** Direct attachments and seed-space copies use the same fixed tree joint. */
  static function attach(definition:AssemblyDefinition, links:Array<RigidPlacement>,
      parts:Map<String, String>):Map<String, Bool> {
    final attached = Map<String, Bool>();
    final components = [for (item in definition.definitions) item.id => item];
    for (link in links) {
      final parent = components.get("linked:" + parts.get(link.parent));
      final child = components.get("linked:" + parts.get(link.child));
      if (parent == null || child == null) throw Exception("Missing component for " + link.id);
      final origin = "pattern-origin";
      if (!child.connectors.exists(item -> item.name == origin))
        child.connectors.push({name: origin, frame: AssemblyFrames.identity()});
      final anchor = link.id.contains("/") ? link.id : "placement/" + link.id;
      parent.connectors.push({name: anchor, frame: link.local});
      definition.joints.push({
        id: anchor, type: AssemblyJointType.Fixed, role: AssemblyJointRole.Tree,
        parent: link.parent, parentConnector: anchor, child: link.child, childConnector: origin,
        axis: AssemblyVector(0, 0, 1),
        limits: {lower: null, upper: null, velocity: null, effort: null}, defaultValue: 0
      });
      attached.set(link.child, true);
    }
    return attached;
  }

  /** Read the accepted CAD placements. Nothing here writes to the CAD document or the source. */
  internal static function publish(source:RecipeDocument, assembly:RecipeAssembly, cad:Document,
      generated:Null<AssemblyDefinition>, allowances:Null<(String, String) -> Null<Float>>):AssemblyView {
    var definition:AssemblyDefinition = generated ?? {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "recipe-assembly",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [],
      joints: []
    };
    final parts = Map<String, String>();
    final known = [for (entry in definition.definitions) entry.id => true];
    for (part in assembly.linked) {
      final componentId = "linked:" + part.key;
      if (!known.exists(componentId)) {
        definition.definitions.push({id: componentId, connectors: []});
        known.set(componentId, true);
      }
      definition.occurrences.push({id: part.id, definition: componentId, initialPose: part.pose});
      parts.set(part.id, part.key);
    }

    final instances = Map<String, InstanceElement>();
    for (element in cad.allElements()) {
      if (element is InstanceElement) {
        final property = element.property(RecipeDocument.occurrenceProperty)
          ?? throw Exception("Missing occurrence");
        instances.set(property.value.asString(), element);
      }
    }
    function instance(id:String):InstanceElement return instances.get(id)
      ?? throw Exception("Missing instance for #" + id);
    final attached = attach(definition, assembly.attachments, parts);
    var state = AssemblyState(definition);
    for (part in assembly.linked) {
      if (!attached.exists(part.id)) {
        state.setRootPose(part.id,
          PlacementFrames.toAssemblyFrame(cad.worldPlacement(instance(part.id))));
      }
    }
    // Coordinates are in the units of the assembly state: millimetres and radians.
    final motions = [for (joint in assembly.prismatic)
      {id: joint.id, mate: joint.mate, type: AssemblyJointType.Prismatic, value: joint.position}];
    for (joint in assembly.revolute) {
      motions.push({
        id: joint.id,
        mate: joint.mate,
        type: AssemblyJointType.Revolute,
        // A bounded joint keeps accumulated turns, so its coordinate stays inside the authored range.
        value: (joint.lower == null && joint.upper == null ? joint.angle % 360 : joint.angle) * Math.PI / 180
      });
    }
    if (motions.length > 0) {
      // Joint zero is the placement before motion. The added connectors must not reach the machine's records.
      definition = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(definition));
      for (motion in motions) {
        final mate = motion.mate;
        final parent = instance(mate.parent).shape();
        final direction = mate.travelDirection(parent);
        final posed = state.worldPose(mate.child);
        var zero:AssemblyFrame;
        if (motion.type == AssemblyJointType.Prismatic) {
          zero = AssemblyFrames.translated(posed,
            -direction.x * motion.value, -direction.y * motion.value, -direction.z * motion.value);
        }
        else {
          // Undo the turn about the mate's line, which need not pass through the part or world origin.
          final point = mate.linePoint(parent);
          final back = AssemblyFrames.axisMotion(motion.type,
            AssemblyVector(direction.x, direction.y, direction.z), -motion.value);
          zero = AssemblyFrames.compose(AssemblyFrames.translation(point.x, point.y, point.z),
            AssemblyFrames.compose(back,
            AssemblyFrames.compose(AssemblyFrames.translation(-point.x, -point.y, -point.z), posed)));
        }
        state.setRootPose(mate.child, zero);
      }
      final rest = state.record();
      for (motion in motions) {
        final mate = motion.mate;
        final parent = instance(mate.parent).shape();
        final point = mate.linePoint(parent);
        final direction = mate.travelDirection(parent);
        final conversion = makeAxisJoint(definition, rest, {
          id: motion.id,
          type: motion.type,
          parent: mate.parent,
          child: mate.child,
          point: [point.x, point.y, point.z],
          axis: [direction.x, direction.y, direction.z]
        });
        for (component in definition.definitions) {
          if (component.id == conversion.parentComponent) component.connectors.push(conversion.parentConnector);
          if (component.id == conversion.childComponent) component.connectors.push(conversion.childConnector);
        }
        definition.joints.push(conversion.joint);
      }
      // After every conversion: earlier joints stay at coordinate zero while later ones are derived.
      for (i in 0...definition.joints.length) {
        final joint = definition.joints[i];
        for (slide in assembly.prismatic) {
          if (slide.id == joint.id) {
            definition.joints[i] = bound(joint, slide.position,
              slide.lower,
              slide.upper, 1);
          }
        }
        for (turn in assembly.revolute) {
          if (turn.id == joint.id) {
            definition.joints[i] = bound(joint,
              turn.angle * Math.PI / 180, turn.lower, turn.upper, Math.PI / 180);
          }
        }
      }
      state = AssemblyState(definition);
      for (part in assembly.linked) {
        if (!attached.exists(part.id)
          && !motions.exists(motion -> motion.mate.child == part.id)) {
          state.setRootPose(part.id, PlacementFrames.toAssemblyFrame(cad.worldPlacement(instance(part.id))));
        }
      }
      for (motion in motions) state.setJoint(motion.id, motion.value);
    }

    final entries:Array<AssemblyViewOccurrence> = [];
    final relations = Map<String, Array<DirectedPlacement>>();
    for (occurrence in definition.occurrences) {
      final id = occurrence.id;
      // A generated path such as `f2/1` belongs to the authored block named by its first segment.
      final owner = id.split("/")[0];
      final block = source.document.byId(owner) ?? throw Exception("Missing source for occurrence #" + id);
      final directed:Array<DirectedPlacement> = [];
      relations.set(id, directed);
      entries.push({
        path: id,
        occurrenceId: id,
        source: {id: owner, kind: block.kind, start: block.start, labels: block.labels.copy()},
        part: parts.get(id),
        directed: directed
      });
    }
    function rules(id:String):Array<DirectedPlacement> return relations.get(id)
      ?? throw Exception("Missing driven occurrence #" + id);
    for (mate in assembly.mates) {
      rules(mate.child).push({
        relation: mate.id,
        parent: mate.parent,
        axes: [mate.axis],
        orientation: false
      });
    }
    for (mate in assembly.coaxial) {
      rules(mate.child).push({
        relation: mate.id,
        parent: mate.parent,
        axes: ["x", "y", "z"].filter(axis -> mate.drives(axis)),
        orientation: true
      });
    }
    return AssemblyView(definition, state.record(), entries,
      allowances, AssemblyRelations(assembly, entries));
  }

  /** Build a tree joint along `spec.axis` through `spec.point` at coordinate 0 in `state`, with local connectors. */
  static function makeAxisJoint(definition:AssemblyDefinition, state:AssemblyStateRecord, spec:{
    id:String,
    type:AssemblyJointType,
    parent:String,
    child:String,
    point:Array<Float>,
    axis:Array<Float>
  }):{
    joint:KinematicJoint,
    parentComponent:String,
    parentConnector:AssemblyConnector,
    childComponent:String,
    childConnector:AssemblyConnector
  } {
    final current = AssemblyState(definition, state);
    final world = frameAlong(spec.point, spec.axis);
    final parentPose = current.worldPose(spec.parent);
    final childPose = current.worldPose(spec.child);
    var parentComponent = "";
    var childComponent = "";
    for (occurrence in definition.occurrences) {
      if (occurrence.id == spec.parent) parentComponent = occurrence.definition;
      if (occurrence.id == spec.child) childComponent = occurrence.definition;
    }
    final parentConnector:AssemblyConnector = {
      name: spec.id + "-parent",
      frame: AssemblyFrames.compose(AssemblyFrames.inverse(parentPose), world)
    };
    final childConnector:AssemblyConnector = {
      name: spec.id + "-child",
      frame: AssemblyFrames.compose(AssemblyFrames.inverse(childPose), world)
    };
    final joint:KinematicJoint = {
      id: spec.id,
      type: spec.type,
      role: AssemblyJointRole.Tree,
      parent: spec.parent,
      parentConnector: parentConnector.name,
      child: spec.child,
      childConnector: childConnector.name,
      axis: AssemblyVector(0, 0, 1),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0
    };
    return {
      joint: joint,
      parentComponent: parentComponent,
      parentConnector: parentConnector,
      childComponent: childComponent,
      childConnector: childConnector
    };
  }

  /** A frame at `point` with z along unit `axis` (x any direction across it). */
  static function frameAlong(point:Array<Float>, axis:Array<Float>):AssemblyFrame {
    final ax = Math.abs(axis[0]);
    final ay = Math.abs(axis[1]);
    final az = Math.abs(axis[2]);
    final hint = if (ax <= ay && ax <= az) [1.0, 0.0, 0.0] else if (ay <= az) [0.0, 1.0, 0.0] else [0.0, 0.0, 1.0];
    final along = hint[0] * axis[0] + hint[1] * axis[1] + hint[2] * axis[2];
    var x = [hint[0] - along * axis[0], hint[1] - along * axis[1], hint[2] - along * axis[2]];
    final length = Math.sqrt(x[0] * x[0] + x[1] * x[1] + x[2] * x[2]);
    x = [x[0] / length, x[1] / length, x[2] / length];
    final y = [axis[1] * x[2] - axis[2] * x[1], axis[2] * x[0] - axis[0] * x[2], axis[0] * x[1] - axis[1] * x[0]];
    return AssemblyFrames.fromRotationMatrix(point[0], point[1], point[2],
      [x[0], y[0], axis[0], x[1], y[1], axis[1], x[2], y[2], axis[2]]);
  }
}
