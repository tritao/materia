import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.testing.GantryClearanceChecks;

/** Geometry and physical assembly acceptance for both full-sheet bed lengths. */
class SheetRouterChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw 'Sheet router: ' + label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.isFinite(a) && Math.abs(a - b) < 1e-6,
    label + ': ' + a + ' vs ' + b);
  static function mesh():Void {
    final machine = SheetRouter();
    final definition = machine.definition();
    final state = AssemblyState(definition);
    final wheel = machine.component("pinionX");
    final longRack = machine.component("rackX");
    final rack =
      materia.machine.motion
      .transmission.HelicalRack(materia.machine.motion.transmission.RackGeometry.nominalHelical(longRack)
      .values().setInteger("teeth",
      80));
    final mount = machine.rackMountFor({id: "x", lower: 0.0, upper: 0.0, initial: 0.0}, longRack, "beam");
    // Crop a tooth witness only; no cropped rack is installed without support.
    final location = materia.machine.assembly.RackMesh.layout({id: "x", lower: 0.0, upper: 0.0, initial: 0.0},
      [1.0, 0.0, 0.0],
      wheel,
      machine.zeroPose("pinionX"),
      F.compose(machine.zeroPose(mount.host), mount.datum),
      rack);
    materia.machine.assembly.PosedParts.scope(posed -> {
      final placedRack = posed.posed(rack, location.pose);
      defer placedRack.close();
      for (step in 0...11) {
        state.setJoint("x", step * 0.5);
        state.forwardKinematics();
        final placed = posed.posed(wheel, state.worldPose("pinionX")),
          common = placed.intersect(placedRack);
        final volume = common.volume();
        common.close();
        placed.close();
        println("SR3 tooth sweep " + step + ": " + volume + " mm3");
        _ = std.io.Stdio.stdout().flush();
        check(volume < 0.05, "helical tooth clearance over one pitch: " + volume);
      }
    });
  }
  public static function run():Void {
    final short =
      materia.machine.motion.transmission.HelicalRack(materia.machine.component.ComponentValues().setInteger("teeth",
      80)).geometry();
    final segmented =
      materia.machine.motion.transmission.HelicalRack(materia.machine.component.ComponentValues().setInteger("teeth",
      81)).geometry();
    check(segmented.valid(), "segmented full-length rack is a valid compound");
    near(segmented.volume() / 81, short.volume() / 80, "whole-pitch rack segmentation preserves volume");
    short.close();
    segmented.close();
    for (length in [2600.0, 3150.0]) {
      println('SR3 building ' + length);
      _ = std.io.Stdio.stdout().flush();
      final machine = SheetRouter(SheetRouterSpec(length));
      machine.check().throwIfErrors();
      check(machine.component('blockYLeftRear') != null && machine.component('blockYRightRear') != null,
        'two Y blocks per side');
      check(machine.component('railPadYLeft').materialSpec() == 'steel', 'steel replication rail pads');
      final definition = machine.definition();
      final state = AssemblyState(definition);
      final start = state.worldConnector('spindle', 'gauge');
      final samples:Array<Array<Float>> = [];
      for (x in [0.0, 800.0, 1600.0]) {
        for (y in [0.0, length / 2, length, length + 300]) {
          for (z in [
            0.0,
            machine.routerSpec.travelZ / 2,
            machine.routerSpec.travelZ
          ]) {
            state.setJoint('x', x);
            state.setJoint('y', y);
            state.setJoint('z', z);
            state.forwardKinematics();
            final gauge = state.worldConnector('spindle', 'gauge');
            near(gauge.x - start.x, x, 'corner X');
            near(gauge.y - start.y, y, 'corner Y');
            near(gauge.z - start.z, -z, 'corner Z');
            if (y <= length) samples.push([x, y, z]);
          }
        }
      }
      for (i in 0...8) {
        final pocket = F.compose(machine.zeroPose('fork${i+1}'),
          machine.component('fork${i+1}').connector('pocket').frame);
        // Holder fork seat is 8 mm below gauge; travel from the open side at the same Z.
        final gauge = F.translation(pocket.x, pocket.y, pocket.z + 8);
        final q = machine.gaugeCoordinates(gauge);
        state.setJoint('x', q[0]);
        state.setJoint('y', q[1]);
        state.setJoint('z', q[2]);
        state.forwardKinematics();
        final shoe = state.worldPose('shoe');
        check(shoe.z - machine.shoe.n('brushLength') > pocket.z, 'raised shoe clears fork');
        samples.push(q);
        check(q[0] >= 0
          && q[0] <= 1600 && q[1] >= 0 && q[1] <= length + 300 && q[2] >= 0 && q[2] <= machine.routerSpec.travelZ,
          'rack pocket reachable ' + i);
        final approach = F.compose(machine.zeroPose('fork${i+1}'),
          machine.component('fork${i+1}').connector('approach').frame);
        near(approach.x, pocket.x, 'fork opens along Y');
        check(approach.y < pocket.y && approach.y > machine.workOrigin.y + length + 20,
          'fork approach stays beyond the full sheet');
        final entry = machine.gaugeCoordinates(F.translation(approach.x, approach.y, gauge.z));
        samples.push(entry);
        samples.push([q[0], (entry[1] + q[1]) / 2, q[2]]);
        samples.push([entry[0], entry[1], q[2] / 2]);
      }
      check(machine.gaugeZero.z - machine.routerSpec.longestTool > machine.boardTop + machine.routerSpec.sheetThickness,
        'longest tool clears full sheet when raised');
      final beam = machine.zeroPose('beam');
      check(beam.z - 100 - machine.boardTop >= 150, 'gantry clears board by at least 150 mm');
      for (binding in machine.cableChainBindings) {
        check(binding.chain.n('travel') == (binding.axis == 'x' ? 1600 : length + 300) + 2 * binding.positionOffset,
          'chain covers axis travel');
        for (position in [-binding.positionOffset, binding.travel + binding.positionOffset]) {
          final part = machine.cableChainGeometry(binding.axis, position);
          check(part.valid() && part.volume() > 0, 'posed chain is valid');
          part.close();
        }
      }
      println('SR3 layout verified ' + length);
      _ = std.io.Stdio.stdout().flush();
      if (std.process.Environment.arguments().contains("--layout-only")) continue;
      final scene = AssemblyPreview.scene(machine, 'sheet-router-$length', 256);
      final compiled = scene.assemblyDefinition;
      if (compiled == null) throw "Sheet router has no compiled assembly";
      final model = materia.cadbridge.AssemblySimulationBridge.toRobotModel(compiled,
        materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(scene),
        scene.assemblyState).model;
      check(model.validate().length == 0, "full physical model validates");
      println('SR3 scene compiled ' + length);
      _ = std.io.Stdio.stdout().flush();
      if (!std.process.Environment.arguments().contains("--skip-clearance")) {
        final clearance = GantryClearanceChecks(machine,
          compiled,
          [{a: "shoeLiftCylinder", b: "shoeLiftRod"}, {a: "rackCoverLiftCylinder", b: "rackCoverLiftRod"}]);
        defer clearance.close();
        for (q in samples) {
          if (std.process.Environment.variable("MACHINEKIT_PREVIEW_TRACE") == "1") {
            println("SR3 clearance " + length + " " + q.join(","));
            _ = std.io.Stdio.stdout().flush();
          }
          state.setJoint('x', q[0]);
          state.setJoint('y', q[1]);
          state.setJoint('z', q[2]);
          state.forwardKinematics();
          clearance.check(state);
          assertions++;
        }
      }
      final mass = machine.massProperties(state);
      check(mass.mass > 0 && Math.isFinite(mass.mass), 'finite assembly mass');
      check(machine.billOfMaterials().lines().length > 50, 'complete assembly BOM');
      println('SR3 '
        + length + ' mass ' + mass.mass + ' kg, BOM ' + machine.billOfMaterials().lines().length + ' lines');
    }
    println('Sheet router SR3: ' + assertions + ' assertions passed');
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("--mesh-only")) mesh();
    else run();
  }
}
