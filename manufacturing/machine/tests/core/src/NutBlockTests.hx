import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.assembly.AxisBuilder;
import materia.machine.component.ManufacturingRoute;
import materia.machine.component.ManufacturingRoute.RouteKind;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.motion.BallNut;
import materia.machine.motion.NutBlock;
import materia.machine.motion.SfuNut;

/** The nut mounting cut-out and nut block (L3 of the hobber frame plan). */
class NutBlockTests {
  static function check(condition:Bool, message:String):Void {
    if (!condition) throw 'Nut block: $message';
  }

  static function rejects(action:() -> Void, label:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, '$label should be rejected');
  }

  /** The nut seated on the block, the block placed at the origin. */
  static function seated(nut:materia.machine.motion.LeadScrewNut, host:materia.machine.component.MachineComponent,
      nutPose:materia.assembly.AssemblyRecord.AssemblyFrame):AxisBuilder {
    final builder = AxisBuilder();
    builder.place("block", host, AssemblyFrames.translation(0, 0, 0));
    builder.attach("nut", nut, nutPose, "block");
    return builder;
  }

  static function cutouts():Void {
    for (nut in [(SfuNut("SFU1605", 13):materia.machine.motion.LeadScrewNut), BallNut()]) {
      final face = nut.mountingFace();
      check(face != null, "a flanged nut has a mounting face");
      if (face == null) return;
      final tool = face.tool(10);
      check(tool.volume() > 0, "the nut's cut-out has volume");
      tool.close();
      final designation = nut.designation;
      var cut = designation.startIndex();
      var count = 0;
      while (count < 20 && !cut.equals(designation.endIndex())) {
        cut = designation.indexAfter(cut);
        count++;
      }
      final block = NutBlock("NB-" + designation.slice(designation.startIndex(), cut), nut, 25);
      check(block.centreHeight == 25 && block.width >= nut.flangeDiameter + 2 * NutBlock.EDGE,
        "block sized from the nut");
      final sound = AssemblyIntegrity.check(seated(nut, block, block.nutPose()), {strict: true});
      check(sound.errors().length == 0,
        'a nut on its block should be sound, found: ${[for (item in sound.errors()) item.message].join("; ")}');
      // A plain bar with no bore and no holes is not cut for the nut.
      final plain = GantryPlate("NB-PLAIN", "Plain bar", block.width, block.length, block.thickness);
      final wrong = AssemblyIntegrity.check(seated(nut, plain,
        AssemblyFrames.compose(AssemblyFrames.translation(0, block.length / 2 - 25, 0), block.nutPose())),
        {flangeCutouts: true});
      check([for (item in wrong.errors()) item.code].contains("integrity.mount.cutout"),
        "an uncut bar lacks the nut's cut-out");
      rejects(() -> NutBlock("NB-LOW", nut, nut.flangeDiameter / 2 - 2), "a centre height under the flange rim");
    }
    rejects(() -> NutBlock("NB-BARREL",
      materia.machine.motion.LeadScrewNut(materia.machine.motion.LeadScrewThread(MetricTrapezoidal, 8, 2, 4), 4, false),
      30), "an unflanged nut");
  }

  /** The hole list of the drawing package: bore, flange holes through, base holes blind, all on the bar. */
  static function holeList():Void {
    final nut = BallNut();
    final block = NutBlock("NB-HOLES", nut, 28);
    final holes = block.holes();
    final body = block.geometry();
    final box = body.shape.bounds();
    final lo = box.get_min();
    final hi = box.get_max();
    check(holes.length == 1 + nut.boltCount + 2, "a bore, the flange holes and two base holes: " + holes.length);
    check(holes[0].kind == "bore" && holes[0].diameter > nut.bodyDiameter, "the bore clears the barrel");
    for (h in holes) {
      check(h.position[0] >= lo.get_x() - 1e-6 && h.position[0] <= hi.get_x() + 1e-6
        && h.position[1] >= lo.get_y() - 1e-6
        && h.position[1] <= hi.get_y() + 1e-6 && h.position[2] >= lo.get_z() - 1e-6
        && h.position[2] <= hi.get_z() + 1e-6, 'hole ${h.id} mouth on the bar');
      check(h.kind != "tapped" || (h.thread != null && h.diameter < h.nominal),
        'tapped hole ${h.id} is cut at the tap drill');
    }
    final base = holes.filter(h -> h.thread == NutBlock.BASE_THREAD);
    check(base.length == 2 && base[0].depth == NutBlock.BASE_DEPTH, "two blind base holes");
    body.close();
  }

  /** A pinned block (crash locating): two Ø6 dowel faces on the base end, clear of the base screws, the flange bolts and the bore; an unpinned one has none. */
  static function pinned():Void {
    final nut = BallNut();
    final plain = NutBlock("NB-PLAIN", nut, 28);
    final block = NutBlock("NB-PINNED", nut, 28, {pinned: true});
    check(plain.pinnedFaces().length == 0 && !plain.machinable(), "an unpinned block declares no dowels");
    final faces = block.pinnedFaces();
    check(faces.length == 1 && faces[0].holes.length == 2 && faces[0].diameter == NutBlock.PIN_DIAMETER
      && faces[0].depth == NutBlock.PIN_DEPTH && block.machinable(),
      "a pinned block declares two Ø6 dowels and cuts them");
    check(block.designation != plain.designation && block.revisionFingerprint() != plain.revisionFingerprint(),
      "pinning changes the part number and its revision");
    check(block.pinned && !plain.pinned && block.values().boolean("pinned"), "the recipe carries the pinned flag");
    // The Y block's 16 mm screw spacing leaves no room between the screws: refused.
    rejects(() -> NutBlock("NB-Y", nut, 34, {thickness: 20, baseEdge: 22, baseDepth: 10, pinned: true}),
      "dowels between base screws 16 mm apart");
    // Too low: the dowel would meet the flange bolts.
    rejects(() -> NutBlock("NB-LOW", nut, 25, {pinned: true}),
      "dowels that would meet the flange bolts");
  }

  static function routes():Void {
    final nut = BallNut();
    final block = NutBlock("NB-ROUTE", nut, 25);
    final route = ManufacturingRoute.of(block);
    check(route != null && route.kind == RouteKind.GroundStock && route.machinedFaces().length == 2,
      "the nut block is cut from ground stock with two machined faces");
    if (route == null) return;
    final bom = block.bom;
    check(bom.procurement != null && ProcurementCodec.document(bom.procurement).process == route.process(),
      "the BOM's Make process is the route's");
    final builder = seated(nut, block, block.nutPose());
    final listed = builder.manufacturingRoutes();
    check(listed.length == 1 && listed[0].partNumber == bom.partNumber && listed[0].route == route,
      "the assembly lists its parts' routes by part number");
  }

  public static function run():Void {
    cutouts();
    holeList();
    pinned();
    routes();
    println("nut block: cut-out, block, ground stock rows and routes pass");
  }
}

/** Standalone run. */
function main():Void NutBlockTests.run();
