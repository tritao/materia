import hobber.HobberCarriageRib;
import hobber.HobberChipCover;
import hobber.HobberDriveBar;
import hobber.HobberDrives;
import hobber.HobberPadBolts;
import hobber.HobberScaleSeat;
import hobber.HobberScales;
import hobber.HobberSkeleton;
import hobber.HobberXCarriage;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames as F;
import materia.machine.assembly.AxisBuilder;
import materia.machine.component.ComponentValues;
import materia.machine.design.DesignRequirement;
import materia.machine.motion.LinearRailBlock;

class HobberXAxis extends HobberUnit {

  public function new(skeleton:HobberSkeleton, cutDistance:Float, minX:Float) {
    super("xAxis", skeleton);
    final centre = 0.0;
    for (placed in layout.rails("bed", layout.foundationPlacements("bed"))) {
      externalPart(placed.memberId, placed.rail, layout.inMachine(placed.pose), "foundation",
        "bed-" + placed.insertId, layout.inMachine(placed.contact), true);
    }
    // The prismatic joint is the guide block on its rail; the carriage is fixed to that block and carries the others.
    for (side in [-1, 1]) {
      for (row in [layout.xBlockFront, layout.xBlockRear]) {
        final id = "blockX" + (side < 0 ? "Left" : "Right") + (row == layout.xBlockFront ? "" : "Front");
        final block = LinearRailBlock.metric("HGH25CA", LinearRailBlock.SUPPLIER);
        final pose = AxisBuilder.orient(-side * layout.bedRailCentre, centre + row, heights.xGuideOriginZ,
          [0.0, 0, 1], [
            0.0,
            1,
            0
          ]);
        final top = F.alongY(-side * layout.bedRailCentre, centre + row, heights.xCarriageBottomZ, 0, 0, 1);
        if (id == "blockXLeft") {
          addComponent(id, block, pose);
          moving("X", Prismatic, "railXLeft", id, {
            origin: layout.alignedAt(0, 0, heights.xGuideOriginZ),
            direction: [0.0, 1, 0],
            initial: cutDistance,
            lower: minX,
            upper: layout.xRetract
          });
          fixedPart("Xbridge", HobberXCarriage(layout), layout.inMachine(layout.xCarriageSeat()), id, top);
        } else {
          fixedPart(id, block, pose, "Xbridge", top);
        }
      }
    }
    for (role in HobberCarriageRib.ROLES) {
      final rib = HobberCarriageRib(layout, ComponentValues().setToken("role", role));
      final b = rib.band();
      fixedPart("Xrib-" + role, rib, layout.inMachine(rib.interfaceFrame(-1)), "Xbridge",
        F.alongY(-((b.low + b.high) / 2), 263, heights.xCarriageBottomZ, 0, 0, 1));
    }
    host("carriage", "Xbridge");
    group("Drive");
    final axis = HobberDrives.x(layout);
    for (support in ["fixed", "floating"]) {
      final id = HobberDrives.barMember(axis.id, support);
      final face = HobberPadBolts.face(axis, support);
      externalPart(id, HobberDriveBar(layout, axis.id, support),
        layout.inMachine(HobberDriveBar.frameFor(axis, support)), "foundation",
        axis.id == "X" ? "bed-driveSeat" : "column-driveSeat", layout.inMachine(face.frame), true);
    }
    drive(axis, HobberDrives.barMember("X", "fixed"), HobberDrives.barMember("X", "floating"), "Xbridge",
      cutDistance);
    final scaleX = HobberScales.x(layout);
    group("Scale");
    externalPart("XscaleSeat", HobberScaleSeat(layout, "X"), layout.inMachine(HobberScaleSeat.frameFor(scaleX)),
      "foundation", "bed-casting", scaleBarContact(scaleX));
    scale(scaleX, "XscaleSeat", "Xrib-scale");
    group("Protection");
    for (r in HobberChipCover.installations(layout)) {
      final part = HobberChipCover(layout, ComponentValues().setToken("role", r.role));
      final pose = layout.alignedAt(0, 0, layout.workDatumZ);
      final seat = layout.inMachine(r.seat);
      if (r.parent == "bed/driveSeat") externalPart(r.id, part, pose, "foundation", "bed-driveSeat", seat);
      else fixedPart(r.id, part, pose, r.parent, seat);
    }
    for (p in HobberChipCover.plugs(layout)) {
      fixedPart(p.id, materia.machine.standard.PanelHolePlug(),
        layout.alignedAt(-p.y, p.x, layout.workDatumZ + p.z), p.parent,
        F.alongY(-p.y, p.x, layout.workDatumZ + p.z, 0, 0, -1));
    }

  }

}
