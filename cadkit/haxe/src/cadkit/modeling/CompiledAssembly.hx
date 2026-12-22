package cadkit.modeling;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Immutable assembly topology shared by independent configurations. Edit a separate definition and compile a new model. */
class CompiledAssembly {
  /** Read-only after publication, including all nested records and arrays. */
  public final definition:AssemblyDefinition;
  public final kinematics:AssemblyKinematics;
  @:allow(cadkit.modeling.AssemblyState) final occurrences:Map<String, AssemblyComponentOccurrence> = [];
  @:allow(cadkit.modeling.AssemblyState) final components:Map<String, AssemblyComponentDefinition> = [];
  @:allow(cadkit.modeling.AssemblyState) final joints:Map<String, KinematicJoint> = [];

  function new(definition:AssemblyDefinition) {
    this.definition = definition;
    for (component in definition.definitions) components.set(component.id, component);
    for (occurrence in definition.occurrences) occurrences.set(occurrence.id, occurrence);
    for (joint in definition.joints) joints.set(joint.id, joint);
    kinematics = AssemblyKinematics.compile(definition);
  }

  /** Validates changing coordinates against this model's already validated immutable topology. */
  public function validateState(state:materia.assembly.AssemblyDefinition.AssemblyStateRecord):Void
    AssemblyDefinitionCodec.validateStateForValidatedDefinition(definition, state);

  /** Snapshot caller-owned editable data; later edits cannot affect this model. */
  public static function snapshot(source:AssemblyDefinition):CompiledAssembly {
    AssemblyDefinitionCodec.validate(source);
    return new CompiledAssembly(AssemblyDefinitionFlattener.flatten(source));
  }

  /** Transfer an exclusively owned definition, such as a freshly decoded artifact. The caller must stop editing it. */
  public static function takeOwnership(source:AssemblyDefinition):CompiledAssembly return compileView(source);

  /** Validate and solve the default configuration synchronously. A flat definition
      is borrowed only for this call. Only computed world frames escape. */
  public static function solveDefaultPoses(source:AssemblyDefinition):Map<String, AssemblyFrame> {
    final state = AssemblyState.fromModel(compileView(source));
    state.checkClosures();
    final result:Map<String, AssemblyFrame> = [];
    for (occurrence in state.definition.occurrences) result.set(occurrence.id, state.worldPose(occurrence.id));
    return result;
  }

  static function compileView(source:AssemblyDefinition):CompiledAssembly {
    AssemblyDefinitionCodec.validate(source);
    return new CompiledAssembly(AssemblyDefinitionFlattener.flattenView(source));
  }
}
