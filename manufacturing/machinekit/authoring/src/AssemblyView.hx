package machinekit.authoring;

import cadkit.modeling.AssemblyMateJoints;
import cadkit.modeling.AssemblyMateJoints.AssemblyMateJoint;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.Document;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.PlacementFrames;
import machinekit.assembly.PairAllowances;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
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
  public final relations:AssemblyRelations;
  final structure:AssemblyDefinition;
  final configuration:AssemblyStateRecord;
  final entries:Array<AssemblyViewOccurrence>;
  final quantities:Map<String, Int> = [];
  final byPath:Map<String, AssemblyViewOccurrence>;
  /** Engagement rules between generated components. Null without any. */
  final allowances:Null<PairAllowances>;

  function new(structure:AssemblyDefinition, configuration:AssemblyStateRecord, entries:Array<AssemblyViewOccurrence>,
      allowances:Null<PairAllowances>, relations:AssemblyRelations) {
    this.relations = relations;
    this.allowances = allowances;
    this.structure = structure;
    this.configuration = configuration;
    this.entries = entries;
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
  public function engagementAllowance(a:String, b:String):Null<Float> return allowances?.volume(a, b);

  public function occurrence(path:String):AssemblyViewOccurrence {
    return copy(byPath.get(path) ?? throw new Exception("Unknown occurrence path " + path));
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

  /**
   * A seed-space copy shares the seed's component and has no independent coordinate.
   * Attach its origin to the slot in the seed frame. World-space steps operate on the
   * other side of the seed transform and generally cannot be represented this way.
   */
  static function attachCopies(definition:AssemblyDefinition, patterns:Array<OccurrencePattern>,
      parts:Map<String, String>):Map<String, Bool> {
    final attached = new Map<String, Bool>();
    for (pattern in patterns) {
      if (pattern.space != "seed" || pattern.slots.length == 0) continue;
      final key = "linked:" + parts.get(pattern.seed);
      final component = definition.definitions.find(item -> item.id == key)
        ?? throw new Exception("Missing pattern seed " + pattern.seed);
      final origin = "pattern-origin";
      if (!component.connectors.exists(item -> item.name == origin))
        component.connectors.push({name: origin, frame: AssemblyFrames.identity()});
      for (slot in pattern.slots) {
        final child = pattern.path(slot);
        final anchor = "pattern/" + child;
        component.connectors.push({name: anchor, frame: pattern.pose(slot, AssemblyFrames.identity())});
        definition.joints.push({
          id: anchor, type: AssemblyJointType.Fixed, role: AssemblyJointRole.Tree,
          parent: pattern.seed, parentConnector: anchor, child: child, childConnector: origin,
          axis: new AssemblyVector(0, 0, 1),
          limits: {lower: null, upper: null, velocity: null, effort: null}, defaultValue: 0
        });
        attached.set(child, true);
      }
    }
    return attached;
  }

  /** Read the accepted CAD placements. Nothing here writes to the CAD document or the source. */
  internal static function publish(source:RecipeDocument, assembly:RecipeAssembly, cad:Document):AssemblyView {
    final machine = assembly.machine;
    final generated = machine.components().length == 0 ? null : machine.definition();
    var definition:AssemblyDefinition = generated ?? {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "recipe-assembly",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [],
      joints: []
    };
    final parts = new Map<String, String>();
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

    final instances = new Map<String, InstanceElement>();
    for (element in cad.allElements()) if (element.kind == "instance") {
      final property = element.property(RecipeDocument.occurrenceProperty)
        ?? throw new Exception("Missing occurrence");
      instances.set(cast(property.value, String), cast(element, InstanceElement));
    }
    function instance(id:String):InstanceElement return instances.get(id)
      ?? throw new Exception("Missing instance for #" + id);
    final attached = attachCopies(definition, assembly.patterns, parts);
    var state = new AssemblyState(definition);
    for (part in assembly.linked) if (!attached.exists(part.id)) state.setRootPose(part.id,
      PlacementFrames.toAssemblyFrame(cad.worldPlacement(instance(part.id))));
    // Coordinates are in the units of the assembly state: millimetres and radians.
    final motions = [for (joint in assembly.prismatic)
      {id: joint.id, mate: joint.mate, type: AssemblyJointType.Prismatic, value: joint.position}];
    for (joint in assembly.revolute) motions.push({
      id: joint.id,
      mate: joint.mate,
      type: AssemblyJointType.Revolute,
      // A bounded joint keeps accumulated turns, so its coordinate stays inside the authored range.
      value: (joint.lower == null && joint.upper == null ? joint.angle % 360 : joint.angle) * Math.PI / 180
    });
    if (motions.length > 0) {
      // Joint zero is the placement before motion. The added connectors must not reach the machine's records.
      definition = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(definition));
      for (motion in motions) {
        final mate = motion.mate;
        final parent = instance(mate.parent).shape();
        final direction = mate.travelDirection(parent);
        final posed = state.worldPose(mate.child);
        var zero:AssemblyFrame;
        if (motion.type == AssemblyJointType.Prismatic) zero = AssemblyFrames.translated(posed,
          -direction.x * motion.value, -direction.y * motion.value, -direction.z * motion.value);
        else {
          // Undo the turn about the mate's line, which need not pass through the part or world origin.
          final point = mate.linePoint(parent);
          final back = AssemblyFrames.axisMotion(motion.type,
            new AssemblyVector(direction.x, direction.y, direction.z), -motion.value);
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
        final point = mate.linePoint(parent), direction = mate.travelDirection(parent);
        final conversion = AssemblyMateJoints.convert(definition, rest,
          new AssemblyMateJoint(motion.type, "", mate.parent, mate.child, [mate.id],
          [point.x, point.y, point.z], [direction.x, direction.y, direction.z]), motion.id);
        for (component in definition.definitions) {
          if (component.id == conversion.parentComponent) component.connectors.push(conversion.parentConnector);
          if (component.id == conversion.childComponent) component.connectors.push(conversion.childConnector);
        }
        definition.joints.push(conversion.joint);
      }
      // After every conversion: earlier joints stay at coordinate zero while later ones are derived.
      for (i in 0...definition.joints.length) {
        final joint = definition.joints[i];
        for (slide in assembly.prismatic) if (slide.id == joint.id) definition.joints[i] = bound(joint, slide.position,
          slide.lower,
          slide.upper, 1);
        for (turn in assembly.revolute) if (turn.id == joint.id) definition.joints[i] = bound(joint,
          turn.angle * Math.PI / 180, turn.lower, turn.upper, Math.PI / 180);
      }
      state = new AssemblyState(definition);
      for (part in assembly.linked) if (!attached.exists(part.id)
        && !motions.exists(motion -> motion.mate.child == part.id))
        state.setRootPose(part.id, PlacementFrames.toAssemblyFrame(cad.worldPlacement(instance(part.id))));
      for (motion in motions) state.setJoint(motion.id, motion.value);
    }

    final entries:Array<AssemblyViewOccurrence> = [];
    final relations = new Map<String, Array<DirectedPlacement>>();
    for (occurrence in definition.occurrences) {
      final id = occurrence.id;
      // A generated path such as `f2/1` belongs to the authored block named by its first segment.
      final owner = id.split("/")[0];
      final block = source.document.byId(owner) ?? throw new Exception("Missing source for occurrence #" + id);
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
      ?? throw new Exception("Missing driven occurrence #" + id);
    for (mate in assembly.mates) rules(mate.child).push({
      relation: mate.id,
      parent: mate.parent,
      axes: [mate.axis],
      orientation: false
    });
    for (mate in assembly.coaxial) rules(mate.child).push({
      relation: mate.id,
      parent: mate.parent,
      axes: ["x", "y", "z"].filter(axis -> mate.drives(axis)),
      orientation: true
    });
    return new AssemblyView(definition, state.record(), entries,
      generated == null ? null : PairAllowances.ofAssembly(machine), new AssemblyRelations(assembly, entries));
  }
}
