package materia.cad.modeling;

import materia.assembly.AssemblyCodec;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Joint specification for `AssemblyBuilder.treeJoint` and `AssemblyBuilder.closure`. */
typedef AssemblyJointSpec = {
  id:String,
  type:AssemblyJointType,
  parent:String,
  parentConnector:String,
  child:String,
  childConnector:String,
  axis:AssemblyVector,
  ?defaultValue:Float,
  ?limits:AssemblyJointLimits
}

/** Authors reusable component definitions, occurrences, and semantic joints. */
class AssemblyBuilder {
  final definitions:Array<AssemblyComponentDefinition> = [];
  final occurrences:Array<AssemblyComponentOccurrence> = [];
  final joints:Array<KinematicJoint> = [];
  final byDefinition:Map<String, AssemblyComponentDefinition> = [];
  final byOccurrence:Map<String, AssemblyComponentOccurrence> = [];
  final byJoint:Map<String, Bool> = [];

  public function new(final id:String) {
    if (id == null || id.trim() == "") throw "Assembly needs an ID";
  }

  public function component(id:String):Void {
    if (id == null || id.trim() == ""
      || byDefinition.exists(id)) {
      throw 'Duplicate or empty component definition "$id"';
    }
    final definition:AssemblyComponentDefinition = {id: id, connectors: []};
    definitions.push(definition);
    byDefinition.set(id, definition);
  }

  public function connector(definition:String, name:String, frame:AssemblyFrame):Void {
    final component = requireDefinition(definition);
    if (name == null || name.trim() == "") throw "Assembly connector needs a name";
    for (existing in component.connectors) {
      if (existing.name == name) throw 'Duplicate connector "$definition/$name"';
    }
    AssemblyCodec.validateFrame(frame);
    component.connectors.push({name: name, frame: frame});
  }

  public function instance(id:String, definition:String, ?initialPose:AssemblyFrame):Void {
    if (id == null || id.trim() == ""
      || byOccurrence.exists(id)) {
      throw 'Duplicate or empty assembly occurrence "$id"';
    }
    requireDefinition(definition);
    final occurrence:AssemblyComponentOccurrence = {
      id: id,
      definition: definition,
      initialPose: initialPose ?? AssemblyFrames.identity()
    };
    AssemblyCodec.validateFrame(occurrence.initialPose);
    occurrences.push(occurrence);
    byOccurrence.set(id, occurrence);
  }

  public function treeJoint(spec:AssemblyJointSpec):Void {
    addJoint({
      id: spec.id,
      type: spec.type,
      role: AssemblyJointRole.Tree,
      parent: spec.parent,
      parentConnector: spec.parentConnector,
      child: spec.child,
      childConnector: spec.childConnector,
      axis: spec.axis,
      limits: spec.limits ?? noLimits(),
      defaultValue: spec.defaultValue ?? 0
    });
  }

  public function closure(spec:AssemblyJointSpec):Void {
    addJoint({
      id: spec.id,
      type: spec.type,
      role: AssemblyJointRole.Closure,
      parent: spec.parent,
      parentConnector: spec.parentConnector,
      child: spec.child,
      childConnector: spec.childConnector,
      axis: spec.axis,
      limits: spec.limits ?? noLimits(),
      defaultValue: 0
    });
  }

  public function finish():AssemblyDefinition {
    final result:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: id,
      definitions: definitions.copy(),
      occurrences: occurrences.copy(),
      joints: joints.copy()
    };
    AssemblyDefinitionCodec.validate(result);
    return result;
  }

  function addJoint(joint:KinematicJoint):Void {
    if (joint.id == null
      || joint.id.trim() == "" || byJoint.exists(joint.id)) {
      throw 'Duplicate or empty assembly joint "${joint.id}"';
    }
    final parentOccurrence = requireOccurrence(joint.parent);
    final childOccurrence = requireOccurrence(joint.child);
    if (!hasConnector(requireDefinition(parentOccurrence.definition), joint.parentConnector)
      || !hasConnector(requireDefinition(childOccurrence.definition),
      joint.childConnector)) {
      throw 'Assembly joint "${joint.id}" references a missing connector';
    }
    // Validate the axis and limit values before the joint enters the builder.
    // The complete graph can be temporarily disconnected while authoring, so validate its
    // local fields here and the graph once finish() is called.
    validateJointFields(joint);
    joints.push(joint);
    byJoint.set(joint.id, true);
  }

  function requireDefinition(id:String):AssemblyComponentDefinition {
    final result = byDefinition.get(id);
    if (result == null) throw 'Missing component definition "$id"';
    return result;
  }

  function requireOccurrence(id:String):AssemblyComponentOccurrence {
    final result = byOccurrence.get(id);
    if (result == null) throw 'Missing assembly occurrence "$id"';
    return result;
  }

  static function hasConnector(component:AssemblyComponentDefinition, name:String):Bool {
    for (connector in component.connectors) {
      if (connector.name == name) return true;
    }
    return false;
  }

  static function noLimits():AssemblyJointLimits return {lower: null, upper: null, velocity: null, effort: null};

  static function validateJointFields(joint:KinematicJoint):Void {
    if (joint.axis == null
      || !Math.isFinite(joint.axis.x) || !Math.isFinite(joint.axis.y) || !Math.isFinite(joint.axis.z)
      || Math.abs(Math.sqrt(joint.axis.x * joint.axis.x + joint.axis.y * joint.axis.y + joint.axis.z
      * joint.axis.z) - 1) > 1e-5) {
      throw 'Assembly joint "${joint.id}" axis must be a finite unit vector';
    }
    if (!Math.isFinite(joint.defaultValue)
      || (joint.type == AssemblyJointType.Fixed && joint.defaultValue != 0) || (joint.limits.lower != null
      && joint.defaultValue < joint.limits.lower) || (joint.limits.upper != null && joint.defaultValue
      > joint.limits.upper)) {
      throw 'Assembly joint "${joint.id}" has an invalid default coordinate';
    }
  }
}
