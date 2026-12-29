import SheetRouterAtc.RouterTool;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.milling.routing.Collet;
import materia.machine.milling.routing.ToolHolder;

/** Two-way tool ownership is represented by independent holder roots, including
 * every parked holder. The spindle itself never acquires a second XYZ joint.
 */
class SheetRouterAtcAssembly {
  public final definition:AssemblyDefinition;
  public final roots:Map<Int, String> = Map();
  public final interfaces:Array<{a:String, b:String}> = [];
  final specialParts = PosedParts();
  public function new(public final machine:SheetRouter, final tools:Array<RouterTool>) {
    interfaces.push({a: "shoeLiftCylinder", b: "shoeLiftRod"});
    interfaces.push({a: "rackCoverLiftCylinder", b: "rackCoverLiftRod"});
    for (t in tools) {
      if (t.number == 1 && (t.diameterMm > 12 || t.nominalGaugeTipMm
        > machine.routerSpec.longestTool)) {
        throw "T1 exceeds the original router reference envelope";
      }
      final root = t.number == 1 ? "holder" : 'atcHolder${t.number}';
      roots.set(t.number, root);
      final cutter = t.number == 1 ? "longestTool" : 'atcTool${t.number}';
      if (t.number != 1) {
        final fork = machine.component('fork${t.pocket}');
        final p = F.compose(machine.zeroPose('fork${t.pocket}'), fork.connector("pocket").frame);
        final pose = F.translation(p.x, p.y, p.z + 8);
        final holder = ToolHolder();
        machine.attach(root, holder, pose, "toolRack");
        final nose = F.compose(pose, F.translation(0, 0, -holder.n("gaugeLength")));
        machine.attach('atcCollet${t.number}',
          Collet(ComponentValues().setNumber("toolDiameter", t.diameterMm)),
          nose,
          root);
        machine.attach(cutter,
          RouterAtcCutter(t.diameterMm, t.nominalGaugeTipMm - holder.n("gaugeLength")),
          nose,
          root);
      }
      interfaces.push({a: root, b: "spindle"});
      interfaces.push({a: root, b: 'fork${t.pocket}'});
      interfaces.push({a: cutter, b: "setter"});
    }
    if (!roots.exists(1)) throw "The native ATC fixture requires the router's reference T1";
    definition = materia.assembly.AssemblyDefinitionCodec
      .decode(materia.assembly.AssemblyDefinitionCodec.encode(machine.definition()));
    final rootNames = [for (id in roots) id];
    definition.joints = [for (j in definition.joints) if (!rootNames.contains(j.child)) j];
    if (definition.mates
      != null) {
      definition.mates = [for (m in definition.mates) if (!rootNames.contains(m.second)) m];
    }
    for (o in definition.occurrences) {
      if (rootNames.contains(o.id)) o.grounded = false;
    }
  }
  public function pocket(number:Int):materia.assembly.AssemblyRecord.AssemblyFrame {
    final fork = machine.component('fork$number');
    final p = F.compose(machine.zeroPose('fork$number'),
      fork.connector("pocket").frame);
    return F.translation(p.x, p.y, p.z + 8);
  }
  public function place(state:AssemblyState, atc:SheetRouterAtc):Void {
    state.forwardKinematics();
    final connector = state.worldConnector("spindle", "gauge");
    final gauge = F.translation(connector.x,
      connector.y,
      connector.z);
    for (t in tools) {
      final root = roots.get(t.number);
      if (root == null) throw 'Missing holder root for T${t.number}';
      state.setRootPose(root, atc.loaded == t.number ? gauge : pocket(t.pocket));
    }
    state.forwardKinematics();
  }
  function forbidden(state:AssemblyState, a:String, b:String):Void {
    final compA = machine.component(a);
    final compB = machine.component(b);
    final poseA = state.worldPose(a);
    final poseB = state.worldPose(b);
    final x = specialParts.box(compA, poseA);
    final y = specialParts.box(compB, poseB);
    if (Math.min(x.maxX, y.maxX) - Math.max(x.minX, y.minX) <= 1e-7 || Math.min(x.maxY, y.maxY) - Math.max(x.minY,
      y.minY) <= 1e-7 || Math.min(x.maxZ,
      y.maxZ) - Math.max(x.minZ,
      y.minZ) <= 1e-7) {
      return;
    }
    final placedA = specialParts.posed(compA, poseA);
    final placedB = specialParts.posed(compB, poseB);
    final common = placedA.intersect(placedB);
    final volume = common.volume();
    common.close();
    placedA.close();
    placedB.close();
    if (volume > 0.001) throw 'Unseated ATC contact $a/$b: $volume mm3';
  }
  /** Re-check every blanket interface under its actual seating conditions;
   * the generic gantry checker remains opaque and needs no core changes.
   */
  public function verifySpecial(state:AssemblyState, atc:SheetRouterAtc):Void {
    final spindle = state.worldConnector("spindle", "gauge");
    final setter = state.worldConnector("setter", "trigger");
    for (t in tools) {
      final root = roots.get(t.number);
      if (root == null) throw 'Missing holder root for T${t.number}';
      final holder = state.worldPose(root);
      final seat = pocket(t.pocket);
      final entry = F.compose(machine.zeroPose('fork${t.pocket}'),
        machine.component('fork${t.pocket}').connector("approach").frame);
      final aligned = Math.abs(spindle.x - seat.x) < 1e-5
        && Math.abs(spindle.y - seat.y) < 1e-5 && spindle.z >= seat.z - 1e-5 && spindle.z <= seat.z + 55 + 1e-5;
      if (atc.loaded != t.number && !aligned) forbidden(state, root, "spindle");
      final seated = Math.abs(holder.x - seat.x) < 1e-5
        && Math.abs(holder.z - seat.z) < 1e-5 && holder.y >= entry.y - 1e-5 && holder.y <= seat.y + 1e-5;
      if (!seated) forbidden(state, root, 'fork${t.pocket}');
      final tip = holder.z - t.nominalGaugeTipMm;
      final probing = atc.loaded == t.number && Math.abs(holder.x - setter.x) < 1e-5
        && Math.abs(holder.y - setter.y) < 1e-5 && tip <= setter.z + 2.5 + 1e-5 && tip >= setter.z - 1.5 - 1e-5;
      if (!probing) forbidden(state, t.number == 1 ? "longestTool" : 'atcTool${t.number}', "setter");
    }
  }
  public function close():Void {
    specialParts.close();
  }
}

class RouterAtcCutter extends MachineComponent {
  public function new(final diameter:Float, final length:Float) {
    super('SR7-CUTTER-$diameter-$length', "Router ATC cutter envelope", "steel", true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addConnector("tip", Axis, F.translation(0, 0, -length));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(diameter / 2, -length, 0), "Cutter");
}
