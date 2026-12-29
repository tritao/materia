import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.extrusion.ExtrusionAccessory;
import materia.machine.extrusion.ExtrusionMember;

/** A bracketed U-frame. End caps and slot accessories follow connector mates. */
class ExtrusionFrame extends MachineAssembly {
  public function new(?overrides:Map<String, materia.machine.component.MachineComponent>) {
    super();
    function chosen(id:String,
        fallback:materia.machine.component.MachineComponent):materia.machine.component.MachineComponent {
      final map = overrides;
      return map != null && map.exists(id) ? map.get(id) : fallback;
    }
    function add(id:String,
        fallback:materia.machine.component.MachineComponent,
        ?pose:materia.assembly.AssemblyRecord.AssemblyFrame):Void
      addComponent(id, chosen(id, fallback), pose);
    final rail = cast(chosen("rail", ExtrusionMember("I5-1x1", 300, 11 / 300)), ExtrusionMember);
    final railLength = rail.length;
    final postLength = 200.0;
    add("left-post", ExtrusionMember("I5-1x1", postLength, 0.95));
    add("right-post", ExtrusionMember("I5-1x1", postLength, 0.95),
      AssemblyFrames.translation(railLength + 20, 0, 0));
    final bracket = ExtrusionAccessory.bracket();
    add("left-bracket", bracket);
    add("right-bracket", ExtrusionAccessory.bracket());
    addMate("left-bracket-seat", "fixed", "left-post", "slot-0-0", "left-bracket", "mount");
    addMate("right-bracket-seat", "fixed", "right-post", "slot-2-0", "right-bracket", "mount");
    add("rail", rail);
    addMate("rail-seat", "fixed", "left-bracket", "cross-mount", "rail", "slot-1-0");
    addMemberConnector("rail", "right-nut", rail.section.slotFrame(1, 0, railLength - rail.station * railLength));
    for (side in ["left", "right"]) {
      add(side + "-post-cap", ExtrusionAccessory.cap());
      addMate(side + "-cap-seat", "fixed", side + "-post", "cap-end", side + "-post-cap", "mount");
      add(side + "-post-nut", ExtrusionAccessory.nut());
      addMate(side + "-post-nut-seat", "fixed", side + "-bracket", "mount", side + "-post-nut", "mount");
      add(side + "-rail-nut", ExtrusionAccessory.nut());
      addMate(side + "-rail-nut-seat", "fixed", "rail", side == "left" ? "slot-1-0" : "right-nut",
        side + "-rail-nut", "mount");
      // Thread envelopes are intentionally not intersect-tested with tap-drill holes.
      add(side + "-post-screw", bracket.screw(6));
      addMate(side + "-post-screw-seat", "fixed", side + "-bracket", "screw-0", side + "-post-screw", "head");
      add(side + "-rail-screw", bracket.screw(6));
      addMate(side + "-rail-screw-seat", "fixed", side + "-bracket", "cross-screw-0", side + "-rail-screw", "head");
    }
  }
}
