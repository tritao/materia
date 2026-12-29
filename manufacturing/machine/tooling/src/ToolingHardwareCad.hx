package materia.machine.tooling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.standard.ThreadedRod;

/** Nominal metric stack from the plan's selected screw diameter. */
class ToolingHardwareCad {
  public static function throughBolt(a:MachineAssembly,
      id:String, diameter:Float, grip:Float, pose:AssemblyFrame):Void {
    final members = materia.tooling.casting.ToolingHardwareMembers.throughBolt(id);
    final thread = "M" + '$diameter';
    final washer = FlatWasher.metric(thread);
    final nut = HexNut.metric(thread);
    final length = 5 * Math.ceil((grip + 2 * washer.thickness + nut.height + 1) / 5);
    final screw = SocketHeadCapScrew.metric(thread, length, materia.machine.standard.PropertyClass.Steel88);
    final screwPose = F.compose(pose, F.translation(0, 0, washer.thickness));
    final nutPose = F.compose(pose, F.translation(0, 0, -grip - washer.thickness - nut.height));
    ToolingFastenerFit.requireNut(screw, screwPose, nut, nutPose, id);
    a.addComponent(id, screw, screwPose);
    a.addComponent(members[1], washer, pose);
    a.addComponent(members[2],
      FlatWasher.metric(thread),
      F.compose(pose, F.translation(0, 0, -grip - washer.thickness)));
    a.addComponent(members[3], nut, nutPose);
  }

  /**
   * A planned fixture screw length is a derived number (panel grip plus the thread's minimum insertion). The screw
   * that is bought is the shortest ISO 4762 length that reaches it, so the part number names a purchasable item.
   * The result excludes the washer, like the planned length.
   */
  public static function purchasableFixtureLength(hole:materia.casting.InsertHole, plannedLength:Float):Float {
    final thread = hole.thread;
    if (thread == null) throw "Fixture screw requires a source steel thread";
    final washer = FlatWasher.metric(thread.designation);
    final standard = SocketHeadCapScrew.standardLengthAtLeast(plannedLength + washer.thickness);
    if (standard == null) {
      throw "No standard " + thread.designation + " screw reaches "
        + (plannedLength + washer.thickness) + " mm";
    }
    return standard - washer.thickness;
  }

  /** A nominal study screw into a real source hole. Length excludes its washer.
   * Validate the actual standard component before mutating the assembly.
   */
  public static function fixtureScrew(a:MachineAssembly,
      id:String,
      hole:materia.casting.InsertHole,
      length:Float,
      pose:AssemblyFrame,
      holePose:AssemblyFrame):Void {
    final members = materia.tooling.casting.ToolingHardwareMembers.fixtureScrew(id);
    final thread = hole.thread;
    if (thread == null) throw "Fixture screw requires a source steel thread: " + id;
    final sourceThread = materia.machine.structural.InsertHoles.threadSpec(thread);
    final washer = FlatWasher.metric(thread.designation);
    final screw = SocketHeadCapScrew.metric(thread.designation,
      length + washer.thickness,
      materia.machine.standard.PropertyClass.Steel88);
    if (!screw.threadSpec().matches(sourceThread)) throw "Fixture screw differs from source thread: " + id;
    final screwPose = F.compose(pose, F.translation(0, 0, washer.thickness));
    requireThreadFit(hole,
      holePose,
      {
        shankLength: screw.shankLength(),
        threadedLength: screw.threadedLength(),
        bearingFrame: F.compose(screwPose, screw.bearingFrame())
      },
      id);
    a.addComponent(id, screw, screwPose);
    a.addComponent(members[1], washer, pose);
  }

  /**
   * A stud through a grip no standard screw reaches: threaded rod into the source hole, with a washer and nut where the
   * screw's head would bear. `length` is the planned grip plus insertion, so the tip stops exactly where it was planned
   * and rounding the cut to whole millimetres only lengthens the end outside the nut.
   */
  public static function fixtureStud(a:MachineAssembly,
      id:String,
      hole:materia.casting.InsertHole,
      length:Float,
      pose:AssemblyFrame,
      holePose:AssemblyFrame):Void {
    final members = materia.tooling.casting.ToolingHardwareMembers.fixtureStud(id);
    final thread = hole.thread;
    if (thread == null) throw "Fixture stud requires a source steel thread: " + id;
    final sourceThread = materia.machine.structural.InsertHoles.threadSpec(thread);
    final washer = FlatWasher.metric(thread.designation);
    final nut = HexNut.metric(thread.designation);
    final outside = washer.thickness + nut.height;
    final rod = ThreadedRod.metric(thread.majorDiameter, Math.ceil(length + outside + thread.pitch));
    if (!rod.thread.matches(sourceThread)) throw "Fixture stud differs from source thread: " + id;
    final seat = F.compose(pose, F.translation(0, 0, washer.thickness));
    final inside = length + washer.thickness;
    requireThreadFit(hole,
      holePose,
      {
        shankLength: inside,
        threadedLength: inside,
        bearingFrame: F.compose(seat, F.turnY(Math.PI))
      },
      id);
    a.addComponent(id, rod, F.compose(pose, F.translation(0, 0, rod.length - length)));
    a.addComponent(members[1], washer, pose);
    a.addComponent(members[2], nut, seat);
  }

  static function requireThreadFit(hole:materia.casting.InsertHole, holePose:AssemblyFrame,
      fastener:materia.casting.ThreadedFastenerFit.NominalThreadedFastener, id:String):Void {
    final failures = materia.casting.ThreadedFastenerFit.checkIntervals(hole, holePose, fastener, id)
      .filter(check -> !check.passed);
    if (failures.length > 0) {
      throw "Invalid fixture screw "
        + id + ": " + [for (failure in failures) failure.code + ": " + failure.message].join("; ");
    }
  }
}
