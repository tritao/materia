package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;

/**
 * The volume (mm³) each pair of members may share because the model says they engage: a screw threaded into its part,
 * a mesh of gear or rack teeth, a belt, chain or lead screw in what it drives, and declared process contacts.
 * Pairs without a rule are not listed. Holds only ids and numbers, so it stays valid without the assembly.
 */
class PairAllowances {
  /** Keyed "a|b" both ways. Later rules replace earlier ones for the same pair. */
  final volumes = Map<String, Float>();

  function new() {}

  public static function ofAssembly(assembly:MachineAssembly):PairAllowances return of(assembly.derived(),
    AssemblyIntegrity.MESH_OVERLAP_LIMIT);

  public static function of(flat:FlatAssembly, meshOverlapLimit:Float,
      ?processContacts:Array<{a:String, b:String}>):PairAllowances {
    final rules = PairAllowances();
    for (joint in flat.definition.joints) {
      if (joint.type == AssemblyJointType.Fixed
        && joint.role == AssemblyJointRole.Tree
        && ((flat.member(joint.parent) is materia.machine.standard.ScrewFastener)
        || (flat.member(joint.child) is materia.machine.standard.ScrewFastener))) {
        // A screw or bolt fixed to its part is threaded into it: the thread overlaps the hole's.
        rules.allow(joint.parent, joint.child, Math.POSITIVE_INFINITY);
      }
    }
    for (contact in processContacts ?? []) rules.allow(contact.a, contact.b, Math.POSITIVE_INFINITY);
    for (record in flat.transmissions) {
      switch record.source {
        case LeadScrew(screw, nut):
          rules.allow(screw, nut, Math.POSITIVE_INFINITY);
        case GearMesh(driver, driven):
          rules.allow(driver, driven, meshOverlapLimit);
        case RackAndPinion(pinion, rack):
          if (rack != null) rules.allow(pinion, rack, meshOverlapLimit);
        case TimingBelt(belt, pulley) | BeltIdler(belt, pulley):
          rules.allow(belt, pulley, Math.POSITIVE_INFINITY);
        case BeltReduction(belt, driver, driven):
          rules.allow(belt, driver, Math.POSITIVE_INFINITY);
          rules.allow(belt, driven, Math.POSITIVE_INFINITY);
        case RollerChain(chain, sprocket):
          if (chain != null) rules.allow(chain, sprocket, Math.POSITIVE_INFINITY);
      }
    }
    for (path in flat.beltPaths) {
      if (path.clamp != null) {
        rules.allow(path.belt, path.clamp.instanceId,
          Math.POSITIVE_INFINITY);
      }
    }
    return rules;
  }

  function allow(a:String, b:String, volume:Float):Void {
    volumes.set(a + "|" + b, volume);
    volumes.set(b + "|" + a, volume);
  }

  /** The declared volume for the pair, or null when nothing says the two engage. */
  public function volume(a:String, b:String):Null<Float> return volumes.get(a + "|" + b);

  public function has(a:String, b:String):Bool return volumes.exists(a + "|" + b);
}
