package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.cadbridge.robot.ToolAxisReach;
import materia.machine.assembly.PosedParts;
import materia.machine.standard.ScrewFastener;

/** CAD design checks for ScrewdrivingCellFixture, with named failures; they do not plan a driving mission. */
class ScrewdrivingChecksFixture {
  public static function check(cell:ScrewdrivingCellFixture):Void {
    cell.check().throwIfErrors();
    final fastenings = cell.work.fastenings().require();
    for (fastening in fastenings) {
      final components = [for (member in cell.work.components()) if (member.id
        == fastening.screw.member) member.component];
      final screw = cast(components[0], ScrewFastener);
      if (!cell.tool.spindle
        .bit.matches(screw.screwDrive())) {
        throw 'Bit does not match ${fastening.name()} (${screw.screwDrive()})';
      }
      if (fastening.tightening.torqueNm > cell.tool.spindle.capability.maxTorque)
        throw 'Spindle capacity is below ${fastening.name()} tightening torque';
    }
    if (!cell.tool.spindle.bit.matches(cell.presenter.screw.screwDrive()))
      throw "Bit does not match the presenter screw";
    final state = ScrewdrivingPreviewFixture.state(cell);
    final joints = [for (i in 1...7) 'arm/j$i'];
    final limits = [for (spec in cell.arm.specs) {
      lower: spec.lower, upper: spec.upper
    }];
    final ready = cell.readyPose();
    final targets:Array<{name:String, member:String, connector:String}> = [for (fastening in fastenings) {
      name: fastening.name(), member: "work/" + fastening.screw.member, connector: "head"
    }];
    if (!(cell.tool is materia.machine.screwdriving.BlowFeedTool)) {
      targets.push({
        name: "presenter",
        member: "presenter/screw",
        connector: "head"
      });
    }
    final moving = [for (member in cell.components()) if (member.id.startsWith("arm/tool/")) member.id];
    final fixed = [for (member in cell.components()) if (!member.id.startsWith("arm/")) member.id];
    PosedParts.scope(parts -> {
      for (target in targets) {
        final head = state.worldConnector(target.member, target.connector);
        final direction = AssemblyFrames.transformVector(head, 0, -1, 0);
        final component = [for (member in cell.components()) if (member.id == target.member) member.component][0];
        final screw = cast(component, materia.machine.standard.SocketHeadCapScrew);
        for (out in [0.0, 10.0, 20.0, 30.0, 40.0]) {
          final distance = screw.spec.headHeight + out;
          final position = {
            x: head.x - direction.x * distance,
            y: head.y - direction.y * distance,
            z: head.z - direction.z * distance
          };
          var found:Null<Array<Float>> = null;
          final seeds = [ready];
          for (shoulder in [0.4, 0.8, 1.2]) {
            for (elbow in [0.17, 0.67, 1.17]) {
              seeds.push([
                0.0,
                shoulder,
                elbow,
                0.0,
                Math.PI / 2 - shoulder + elbow,
                0.0
              ]);
            }
          }
          for (seed in seeds) {
            if (found == null) {
              found = ToolAxisReach.solve(state,
                {joints: joints, limits: limits, occurrence: "arm/tool/driver/carrier", connector: "tcp"},
                {position: position, direction: direction},
                seed);
            }
          }
          if (found == null) throw '${target.name}: tool axis is unreachable at $out mm approach';
          for (i in 0...6) state.setJoint(joints[i], found[i]);
          if (out > 0) {
            parts.checkClear(cell,
              state,
              "Screwdriving cell",
              moving,
              fixed,
              (a, b, volume) -> '${target.name}: $a hits $b at approach ($volume mm³)');
          }
        }
      }
    });
  }
}
