import materia.cad.modeling.FootprintGeometry;
import materia.cad.modeling.RoundedRectangle;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.hmi.HandWheel;
import materia.machine.hmi.PanelFacePlate;
import materia.machine.hmi.PanelLayout;
import materia.machine.hmi.PanelLayoutSvg;
import materia.machine.hmi.PartPresets;
import materia.machine.hmi.PlacedPart;
import materia.machine.hmi.RotarySwitch;
import materia.machine.hmi.ThreadedInsert;
import materia.machine.hmi.pendant.PendantBoard;
import materia.machine.hmi.pendant.PendantCase;
import materia.machine.hmi.pendant.PendantCaseDocument;
import materia.machine.hmi.pendant.PendantPresentation;
import materia.machine.hmi.pendant.ReferencePendant;

class PendantTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw message;

  static function rejects(message:String, body:() -> Void):Void {
    var failed = false;
    try body() catch (_:Exception) failed = true;
    check(failed, 'Expected rejection: $message');
  }

  public static function run():Void {
    final layout = ReferencePendant.layout();
    check(layout.problems().length == 0,
      "The reference layout must pass its own checks: " + layout.problems().join(" | "));
    check(layout.controls.length == 12 && layout.width == 114.0 && layout.height == 210.0,
      "Twelve parts on a 114 x 210 mm face");
    check(layout.requiredInnerDepth() == 43.0 && layout.overallHeight() == 48.0 + 3.0 + 38.0,
      "Depth 43, overall " + layout.overallHeight());
    check(Math.abs(layout.partsMassGrams() - 438.4) < 1e-9, "Parts mass " + layout.partsMassGrams());

    // The shell: six posts clear of every part and body, a cable hole, and parts that do not intersect.
    final pendantCase = PendantCase.plan(layout);
    check(pendantCase.posts.length == 6, "Six screw posts");
    for (post in pendantCase.posts) {
      for (c in layout.controls) {
        check(FootprintGeometry.distanceTo(c.keepOut(),
          c.x, c.y, post.x, post.y) >= 6.0, 'A screw head lands on ${c.id}');
        check(FootprintGeometry.distanceTo(c.body(), c.x, c.y, post.x, post.y) >= 4.0 + 1.5 - 1e-9,
          'A post hits the body of ${c.id}');
      }
    }
    check(Math.abs(pendantCase.connectorX) < layout.width / 2 - layout.wall - 15.0,
      "Receptacle hole inside the bottom wall");
    final shellDocument = PendantCaseDocument.shell(pendantCase);
    final shell = shellDocument.part();
    shellDocument.document.close();
    final plateDocument = PendantCaseDocument.plate(pendantCase);
    final plate = plateDocument.part();
    plateDocument.document.close();
    check(shell.solidCount() == 1 && plate.solidCount() == 1, "Shell and plate are each one solid");
    final bounds = shell.shape.bounds();
    check(Math.abs(bounds.get_min().get_z() + (48.0 + PendantCase.BACK_WALL)) < 1e-6
      && Math.abs(bounds.get_max().get_z()) < 1e-6,
      "Shell depth");
    check(Math.abs(bounds.get_max().get_x() - 57.0) < 1e-6 && Math.abs(bounds.get_max().get_y() - 105.0) < 1e-6,
      "Shell outline");
    final touching = plate.intersect(shell);
    check(touching.volume() < 1e-3, "The plate must only rest on the shell: " + touching.volume());
    touching.close();
    // Outer box less the cavity, plus six posts, less the receptacle hole through a 3 mm wall, two strap slots
    // through the back wall, the enabling switch's hole through a 3 mm side wall and the pilot holes.
    final r = PanelFacePlate.CORNER_RADIUS;
    var shellExpected = RoundedRectangle.area(114.0, 210.0,
      r) * 51.0 - RoundedRectangle.area(108.0, 204.0, r - 3.0) * 48.0 + 6 * Math.PI * 20.25 * 48.0 - Math.PI * 8.1 * 8.1
      * 3.0 - 2 * 24.0 * 4.0 * 3.0 - Math.PI * 11.15 * 11.15 * 3.0 - 6 * Math.PI * 2.1 * 2.1 * PendantCase.PILOT_DEPTH;
    // Ribs add material above the floor; posts that run into a wall and ribs that run into a tower overlap it, so the estimate is loose.
    final ribHeight = 48.0 + (pendantCase.boardTop - PendantCase.BOARD_THICKNESS - 1.0);
    for (rib in pendantCase.ribs) shellExpected += rib.w * rib.h * ribHeight;
    check(Math.abs(shell.volume() - shellExpected) / shellExpected < 0.03,
      "Shell volume " + shell.volume() + " vs " + shellExpected);

    // Every post is part of the surrounding structure: it touches a wall, or a rib ties it to one.
    final towers:Array<{x:Float, y:Float, r:Float, name:String}> = [];
    for (p in pendantCase.posts) towers.push({x: p.x, y: p.y, r: PendantCase.POST_DIAMETER / 2, name: "post"});
    final innerX = layout.width / 2 - layout.wall;
    final innerY = layout.height / 2 - layout.wall;
    for (t in towers) {
      final wallGap = Math.min(Math.min(t.x + innerX, innerX - t.x), Math.min(t.y + innerY, innerY - t.y)) - t.r;
      var tied = wallGap <= 0.25;
      for (rib in pendantCase.ribs) {
        if (FootprintGeometry.distanceTo(Rect(rib.w,
          rib.h), rib.x, rib.y, t.x, t.y) <= t.r + 0.3) {
          tied = true;
        }
      }
      check(tied, "A free-standing " + t.name + " at " + t.x + ", " + t.y);
    }
    for (p in pendantCase.posts) {
      check(Math.min(Math.min(p.x + innerX,
        innerX - p.x), Math.min(p.y + innerY, innerY - p.y)) - PendantCase.POST_DIAMETER / 2 <= 0.25,
        "A post stands off its wall at " + p.x + ", " + p.y + " and relies on a rib");
    }

    // Handedness: the reference holds in the left hand and turns with the right, so the selectors are on the right and the E-stop on
    // the left; a left-handed pendant is the mirror image, with its enabling switch on the right wall.
    function xOf(l:PanelLayout, id:String):Float {
      for (c in l.controls) {
        if (c.id == id) return c.x;
      }
      throw "No control " + id;
    }
    check(xOf(layout, "axis") > 0 && xOf(layout, "step") > 0 && xOf(layout, "estop") < 0,
      "Selectors on the right, E-stop on the left");
    final mirrored = ReferencePendant.layout(null, true);
    final mirroredCase = ReferencePendant.pendantCase(null, true);
    check(mirrored.problems().length == 0 && xOf(mirrored, "axis") < 0 && xOf(mirrored, "estop") > 0,
      "The left-handed layout passes its checks, mirrored: " + mirrored.problems().join(" | "));
    final mirroredEnabling = mirroredCase.enabling;
    check(mirroredEnabling != null && mirroredEnabling.x > 0 && mirroredCase.notes.length == 0,
      "A left-handed pendant's enabling switch is on the right wall: " + mirroredCase.notes.join(" | "));

    // What the plan added: standoffs, strap slots, a board behind the shallow parts, the enabling switch and a tongue.
    check(pendantCase.standoffs.length == 4 && pendantCase.strapSlots.length == 2,
      "Four standoffs and two strap slots");
    for (slot in pendantCase.strapSlots) {
      for (c in layout.controls) {
        if (c.behind() > 40.0) {
          check(FootprintGeometry.gap(c.body(),
            c.x,
            c.y,
            Rect(PendantCase.STRAP_SLOT_WIDTH, PendantCase.STRAP_SLOT_HEIGHT),
            slot.x,
            slot.y) >= 1.5 - 1e-9,
            "A strap slot behind the deep " + c.id);
        }
      }
    }
    check(Math.abs(pendantCase.boardTop + (PendantCase.BOSS_HEIGHT + 25.0)) < 1e-9
      && pendantCase.standoffLength == 25.0,
      "The board hangs on 25 mm standoffs behind the 25 mm parts: " + pendantCase.boardTop);
    // The enabling switch lies against the back wall on the left side, where only the E-stop (on the right) is deep.
    final pocket = pendantCase.enabling;
    check(pocket != null && pocket.x < 0 && pendantCase.notes.length == 0,
      "The enabling switch fits on the left: " + pendantCase.notes.join(" | "));
    final boardDocument = PendantCaseDocument.board(pendantCase);
    final board = boardDocument.part();
    boardDocument.document.close();
    check(board.solidCount() == 1 && board.volume() > 0.5 * 104.0 * 200.0 * 1.6 && board.volume() < 104.0 * 200.0 * 1.6,
      "Board envelope " + board.volume() + " solids " + board.solidCount());
    board.close();
    final plain = PanelFacePlate.part(layout, pendantCase.posts);
    check(plate.volume() > plain.volume() + 100.0 && plate.volume() < plain.volume() + 4000.0,
      "The tongue adds material: " + (plate.volume() - plain.volume()));
    plain.close();

    // Every part's solid is clear of the others, the plate and the shell.
    final assembly = ReferencePendant.assembly();
    final report = AssemblyIntegrity.check(assembly);
    check(report.errors().length == 0, "Interference: " + [for (e in report.errors()) e.message].join(" | "));
    // Every wired control but the E-stop is wired to the board: the seven keys' contacts and LEDs, the two selectors' contacts,
    // the display's header and the wheel's four terminals, 56 wires; the board supplies the display and the wheel (the scene
    // below refuses a wheel left without its supply). The E-stop's contacts belong to the cable's safety loop.
    final links = PendantBoard.links(pendantCase.face);
    var wires = 0;
    for (link in links) {
      switch link.port.iface {
        case Plug(_, pins):
          wires += pins;
        default:
          check(false, "A wired port is a plug: " + link.board.name);
      }
    }
    check(links.length == 7 * 2 + 2 + 1 + 4 && wires == 56, "Board links " + links.length + ", wires " + wires);
    check(!links.any(link -> link.control == "estop"), "The E-stop's contacts stay off the board");
    check(assembly.upstream("display/pins",
      "header").port.instanceId == "case/board", "The board supplies the display");
    check(assembly.upstream("jog/wheel/terminals", "VCC").port.instanceId == "case/board",
      "The board supplies the wheel");
    // The hierarchy reads case, jog, selectors, function and cycle keys, with the E-stop and display on their own, and each device is its bodies.
    final ids = [for (c in assembly.components()) c.id];
    for (id in [
      "case/plate",
      "case/shell",
      "case/board",
      "jog/wheel/housing",
      "jog/wheel/wheel",
      "jog/wheel-enable/housing",
      "jog/wheel-enable/cap",
      "selectors/axis/switch",
      "selectors/axis/knob",
      "function-keys/f2/housing",
      "cycle-keys/hold/cap",
      "estop/operator",
      "estop/head",
      "display/glass",
      "display/pcb"
    ]) {
      check(ids.contains(id),
        "Missing member " + id + " in " + ids.join(", "));
    }
    check(ids.length == 95, "Ninety-five members, thirty-three of them hardware: " + ids.length);
    check(ids.contains("fasteners/display-frame") && ids.contains("fasteners/display-screw-4"),
      "The display's frame hardware");
    // Hardware: an insert and a screw in each post and standoff, sized from the pilot holes the shell is cut with.
    check(ids.contains("fasteners/insert-6") && ids.contains("fasteners/screw-6")
      && ids.contains("fasteners/board-insert-4") && ids.contains("fasteners/board-screw-4"),
      "Hardware members");
    final m3 = ThreadedInsert.m3();
    final m25 = ThreadedInsert.m2_5Short();
    check(m3.pilotDiameter == PendantCase.PILOT_DIAMETER && m3.pilotDepth == PendantCase.PILOT_DEPTH,
      "Post pilot matches the M3 insert");
    check(m25.pilotDiameter == PendantCase.STANDOFF_PILOT && m25.pilotDepth == PendantCase.STANDOFF_PILOT_DEPTH,
      "Boss pilot matches the short M2.5 insert");
    // The wheel turns on its housing and each knob on its switch: three joints, the wheel's named for its encoder.
    final joints = assembly.derived().definition.joints;
    final encoders = [for (j in joints) if (j.id == "jog/wheel/encoder") j];
    check(joints.length == 13 && encoders.length == 1,
      "Thirteen joints: the wheel's free encoder, two clicking knobs and a fixed pointer on each knob, a press on each of the seven keys and the E-stop's latching head: "
      + [for (j in joints) j.id].join(", "));
    // The switches click: each knob joint is limited between end stops and has a detent at every position, 30 degrees apart.
    final detentCounts:Map<String, Int> = [];
    for (j in joints) {
      final detents = j.limits.detents;
      if (detents != null && j.id.endsWith("/position")) {
        detentCounts.set(j.id, detents.length);
        final upper = j.limits.upper;
        final lower = j.limits.lower;
        check(upper != null && lower != null && materia.assembly.JointDetents.valid(detents,
          lower, upper) && Math.abs(detents[1] - detents[0] - Math.PI / 6) < 1e-9
          && lower == 0.0 && Math.abs(upper - detents[detents.length - 1]) < 1e-9,
          "Knob detents: " + j.id);
      }
    }
    check(detentCounts.get("selectors/axis/position") == 12 && detentCounts.get("selectors/step/position") == 3,
      "Twelve axis and three step positions: " + [for (k in detentCounts.keys()) k].join(", "));
    check(encoders.length == 1 && encoders[0].limits.detents == null, "The hand wheel's encoder stays free");
    // Each key's cap slides along its axis between released (0) and pressed (the end of its travel), clicking at both.
    final presses = [for (j in joints) if (j.id.endsWith("/press") && j.id != "estop/press") j];
    check(presses.length == 7, "A press joint on each of the seven keys: " + presses.length);
    for (j in presses) {
      final list:Array<Float> = j.limits.detents ?? [];
      check(j.type == "prismatic" && list.length == 2 && j.limits.upper == 0.0 && j.limits.lower != null
        && Math.abs(list[0] - j.limits.lower) < 1e-9 && list[1] == 0.0 && j.limits.lower < 0.0,
        "Key press travel and detents: " + j.id);
      check(j.limits.rest == 0.0, "A key is momentary: its spring returns it to released: " + j.id);
    }
    // The E-stop's head latches: pushed in at the end of its travel, with no spring, and it is the joint the display's chain read-back follows.
    final stops = [for (j in joints) if (j.id == "estop/press") j];
    check(stops.length == 1 && stops[0].limits.rest == null && stops[0].limits.detents != null
      && stops[0].limits.detents.length == 2,
      "The E-stop's head latches in two positions");
    check([for (b in ReferencePendant.displayBindings()) if (b.signal
      == materia.machine.operator.PendantDisplaySignals.ESTOP) b.joint].join(",") == "estop/press",
      "The display reads the chain from the E-stop's head");
    final knobLimits = [for (j in joints) if (j.id == "selectors/axis/position") j.limits][0];
    // The pitch and the first position are the part's: ten positions 10 degrees apart starting at -45 leave 90 degrees of travel.
    final narrow = RotarySwitch(materia.machine.component.ComponentValues().setInteger("positions",
      10).setNumber("detentDegrees",
      10.0).setNumber("startDegrees",
      -45.0));
    final narrowLimits = narrow.joints()[0].limits;
    final narrowDetents:Array<Float> = (narrowLimits == null
      || narrowLimits.detents == null) ? [] : narrowLimits.detents;
    check(narrowLimits != null && narrowDetents.length == 10 && Math.abs(narrowDetents[0] + Math.PI / 4) < 1e-9
      && Math.abs(narrowDetents[1] - narrowDetents[0] - Math.PI / 18) < 1e-9
      && Math.abs(narrowDetents[9] - narrowDetents[0] - 9 * Math.PI / 18) < 1e-9,
      "A narrow pitch and an offset start come from the part");
    final off = Math.PI / 6 * 3 + 0.12;
    check(Math.abs(materia.assembly.JointDetents.snap(knobLimits,
      off) - Math.PI / 6 * 3) < 1e-9 && materia.assembly.JointDetents.snap(null,
      1.234) == 1.234,
      "Snapping goes to the nearest detent and leaves a free joint alone");
    // The exploded view validates against the assembly and moves every member except the shell.
    final scene = materia.machine.assembly.AssemblyPreview.scene(assembly, "pendant");
    final assemblyDefinition = scene.assemblyDefinition;
    if (assemblyDefinition == null) throw "Missing pendant assembly definition";
    final presentation = PendantPresentation.build(assemblyDefinition);
    check(presentation.views.length == 2 && presentation.explode.length == ids.length - 1,
      "Exploded view covers all but the shell: " + presentation.explode.length);
    // Splitting a device does not change the bill of materials: one line per purchase, the bodies included in it.
    final bom = materia.machine.component.Bom();
    for (c in assembly.components()) bom.addComponent(c.component);
    var purchases = 0;
    for (line in bom.lines()) purchases += line.quantity;
    check(purchases == 48,
      "Forty-eight purchases (plate, shell, board, twelve controls, twelve case inserts and screws, twelve standoff sets, the display frame and its fixings): "
      + purchases + " " + [for (l in bom.lines()) l.partNumber + " x" + l.quantity].join(", "));

    // The OLED module against the vendor's 3D model (Waveshare SKU 25742): board 61.5 x 39.5 x 1.6, 4.0 mm from glass front to
    // board back, the connector 3.4 mm further back, the glass 60.5 x 37.
    final oledPart = PartPresets.oled242();
    final oledBodies = oledPart.bodies();
    check(oledBodies != null && oledBodies.length == 8, "The OLED is eight bodies");
    if (oledBodies != null) {
      final oledBoard = oledBodies[0].solid();
      final b = oledBoard.shape.bounds();
      check(Math.abs(b.get_max().get_x() - b.get_min().get_x() - 61.5) < 1e-6 && Math.abs(b.get_max().get_y()
        - b.get_min().get_y() - 39.5) < 1e-6 && Math.abs(b.get_max().get_z() - b.get_min().get_z() - 1.6) < 1e-6,
        "OLED board is 61.5 x 39.5 x 1.6");
      oledBoard.close();
      final whole = oledPart.geometry();
      final w = whole.shape.bounds();
      check(Math.abs(w.get_max().get_z() - -3.0) < 1e-6 && Math.abs(w.get_min().get_z() - -(3.0 + 4.0 + 3.4)) < 1e-6,
        "OLED is 4.0 + 3.4 mm behind the plate: " + w.get_min().get_z());
      whole.close();
    }

    // A textured wheel is a plain solid whose grip and skirt carry cosmetic details; a modelled one has geometry and none.
    final texturedWheel = PartPresets.yumoIsm6045();
    final wheelBodies = texturedWheel.bodies();
    if (wheelBodies != null) {
      final wheelSpec = [for (b in wheelBodies) if (b.id == "wheel") b][0];
      final wheelSolid = wheelSpec.solid();
      final wheelDetails = materia.cad.threads.Details.renderData(wheelSolid.shape);
      check(wheelDetails.length == 2 && wheelSolid.shape.threadedFaces().length == 0,
        "A textured wheel carries a knurl and a scale, and no threads: "
        + wheelDetails.length + " details, " + wheelSolid.shape.threadedFaces().length + " threads");
      final kinds = [for (d in wheelDetails) d.kind];
      check(kinds.contains(materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.KNURL)
        && kinds.contains(materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.GRADUATION),
        "The wheel's details are a knurl and a graduation");
      for (d in wheelDetails) {
        if (d.kind == materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.KNURL) {
          check(d.count == 120 && Math.abs(d.radius - 24.5) < 1e-6 && Math.abs(d.depth - 0.5) < 1e-9,
            "The knurl is 120 teeth 0.5 deep on the 49 mm grip");
        }
      }
      // A detail follows its face through placement.
      final moved = wheelSolid.translated(materia.cad.modeling.Vector(5.0, 0.0, 0.0));
      check(materia.cad.threads.Details.renderData(moved.shape).length == 2, "Details survive placement");
      moved.close();
      wheelSolid.close();
    }
    final modelled = HandWheel(materia.machine.component.ComponentValues().setToken("surfaceDetail", "modelled"));
    final modelledBodies = modelled.bodies();
    if (modelledBodies != null) {
      final modelledSolid = [for (b in modelledBodies) if (b.id == "wheel") b][0].solid();
      check(materia.cad.threads.Details.renderData(modelledSolid.shape).length == 0
        && modelledSolid.shape.subshapeCount(CadKit.ShapeKind.Face) > 400,
        "A modelled wheel is geometry, with no details");
      modelledSolid.close();
    }
    // The detail textures: a knurl tooth and the 100-division scale, with every mip level down to one texel.
    final knurlImage = materia.cad.threads.DetailTexture.knurl(120, 0.5, 24.5, true);
    final scaleImage = materia.cad.threads.DetailTexture.graduation(100, 10, 30.0, 24.5, 12.3, false);
    check(knurlImage.width == 64
      && knurlImage.mips == 7 && scaleImage.width == 2048 && scaleImage.height == 128 && scaleImage.mips == 12,
      "Detail texture sizes and mip counts");
    check(scaleImage.pixels.length > 2048 * 128 * 4 && scaleImage.pixels.length < 2048 * 128 * 4 * 2,
      "A scale texture carries its mip chain");
    var inked = 0;
    for (i in 0...2048 * 128) {
      if (scaleImage.pixels.get(i * 4) < 128) inked++;
    }
    check(inked > 500, "The scale texture has ink: " + inked);

    // The bodies of a device share its declared mass, and the head is the colour the part shows.
    final stop = PartPresets.xb2Es542();
    final stopBodies = stop.expand();
    check(stopBodies != null, "The E-stop expands into bodies");
    if (stopBodies != null) {
      var sum = 0.0;
      for (c in stopBodies.components()) sum += c.component.massProperties().mass;
      check(Math.abs(sum - stop.n("massGrams") / 1000.0) < 1e-9, "Body masses add up to the device: " + sum);
      for (c in stopBodies.components()) {
        check(c.id != "head" || c.component.materialId == "abs-red",
          "The E-stop head is red");
      }
      for (c in stopBodies.components()) {
        check(c.id != "operator" || c.component.materialId == "abs-grey",
          "The E-stop operator is grey");
      }
      // The NC contacts are in the blocks, so the ports sit on that body and not on the base or head.
      final withPorts = [for (c in stopBodies.components()) if (c.component.ports().length > 0) c.id];
      check(withPorts.length == 1 && withPorts[0] == "blocks",
        "The contact ports are on the blocks: " + withPorts.join(", "));
      for (c in stopBodies.components()) {
        if (c.id == "blocks") {
          check(c.component.ports().length == 1
            && c.component.ports()[0].name == "nc1" && c.component.ports()[0].required,
            "One required NC contact port per block");
        }
      }
    }

    final stepDir = std.process.Environment.variable("PENDANT_CASE_STEP_DIR");
    if (stepDir != null && stepDir != "") {
      shell.shape.exportStep(stepDir + "/pendant-shell.step");
      plate.shape.exportStep(stepDir + "/pendant-plate.step");
    }
    shell.close();
    plate.close();
    final drawing = std.process.Environment.variable("PENDANT_SVG");
    if (drawing != null && drawing != "") {
      std.fs.Files.writeText(drawing,
        PanelLayoutSvg.render(layout, 4.0, pendantCase.marks())).unwrap();
    }

    rejects("no room for posts",
      () -> PendantCase.plan(PanelLayout({
        width: 60.0,
        height: 40.0,
        thickness: 3.0,
        wall: 3.0,
        caseInnerDepth: 30.0
      }, [
        PlacedPart("a", PartPresets.pushButton16(), 0.0, 0.0),
        PlacedPart("b", PartPresets.pushButton16(), 18.0, 0.0),
        PlacedPart("c", PartPresets.pushButton16(), -18.0, 0.0)
      ])));
    trace("pendant tests passed");
  }

  public static function main():Void run();
}
