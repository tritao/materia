import hobber.HobberSkeleton;
import hobber.MineralCastBed;
import hobber.MineralCastColumn;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames as F;
import materia.machine.design.DesignRequirement;

class HobberFoundation extends HobberUnit {
  public final bed:MineralCastBed;
  public final column:MineralCastColumn;
  public function new(skeleton:HobberSkeleton) {
    super("foundation", skeleton);
    // The bed and the column size independently (each its own anchors, lifting trials and casting): side by side.
    function sizedBed():materia.machine.structural.MineralFoundation return MineralCastBed(layout);
    function sizedColumn():materia.machine.structural.MineralFoundation return MineralCastColumn(layout);
    final foundations = materia.machine.cache.Parallel.all([sizedBed, sizedColumn]);
    bed = foundations[0] as? MineralCastBed ?? throw Exception("Expected MineralCastBed foundation");
    column = foundations[1] as? MineralCastColumn ?? throw Exception("Expected MineralCastColumn foundation");

    include("bed", bed, heights.foundationBed);
    final footCentres = layout.feet();
    for (i in 0...footCentres.length) {
      group("Leveling feet/Foot " + (i + 1));
      final p = footCentres[i];
      final x = p.x + layout.xNominal().bedCentre;
      final y = p.y;
      final roof = -590 + MineralCastBed.FOOT_ROOF;
      final plateBottom = roof - MineralCastBed.FOOT_PLATE_THICKNESS;
      final plate = materia.machine.structural.LevelingFoot.of(Plate(MineralCastBed.FOOT_PLATE_WIDTH,
        MineralCastBed.FOOT_PLATE_WIDTH,
        MineralCastBed.FOOT_PLATE_THICKNESS,
        26));
      fixedPart("footSeat" + i, plate, layout.alignedAt(-(y), x, layout.workDatumZ + plateBottom), "bed/casting",
        F.alongY(-(y), x, layout.workDatumZ + roof, 0, 0, 1));
      final footThread = materia.machine.standard.FastenerThreads.metric(24, 3);
      final nut = materia.machine.structural.LevelingFoot.of(Nut(Hexagon(36), 19, footThread));
      fixedPart("footNut" + i,
        nut,
        layout.alignedAt(-(y), x, layout.workDatumZ + plateBottom - 19),
        "footSeat" + i,
        F.alongY(-(y), x, layout.workDatumZ + plateBottom, 0, 0, 1));
      fixedPart("footLocknut" + i,
        nut,
        layout.alignedAt(-(y), x, layout.workDatumZ + plateBottom - 38),
        "footNut" + i,
        F.alongY(-(y), x, layout.workDatumZ + plateBottom - 19, 0, 0, 1));
      final foot = materia.machine.structural.LevelingFoot.of(Foot(100,
        15,
        footThread,
        15,
        47 + MineralCastBed.FOOT_ROOF - 2,
        47 + MineralCastBed.FOOT_ROOF - MineralCastBed.FOOT_PLATE_THICKNESS - 19,
        Nominal,
        NoCollar));
      fixedPart("foot" + i, foot, layout.alignedAt(-(y), x, 0), "footNut" + i);
    }
    group("Ungrouped");
    include("column", column, heights.foundationColumn);
    final firstSolePad = layout.columnSolePads()[0];
    externalMate("column-mount", "column/" + firstSolePad.id, "xAxis", "carriage",
      F.alongY(-((firstSolePad.y0 + firstSolePad.y1) / 2), (firstSolePad.x0 + firstSolePad.x1) / 2,
      heights.xCarriageTopZ, 0, 0, 1));
    for (role in ["casting", "tablePlate", "driveSeat", "railLeft", "railRight"]) {
      host("bed-" + role, "bed/" + role, role == "tablePlate" ? "top" : null);
      if (role != "tablePlate") host("column-" + role, "column/" + role);
    }

  }

}
