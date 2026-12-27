import camkit.CamToolingPanels;
import camkit.CamToolingPanels.PanelCamSettings;
import cnckit.CncController;
import cnckit.CncWriter;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelPlan;
import materia.tooling.panel.PanelStockSpec;
import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.setup.Fixture;
import toolpathkit.setup.TravelEnvelope;
import toolpathkit.tool.Tool;

class CamToolingPanelTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function rejects(fn:() -> Void, message:String):Void {
    var actual = "";
    try fn() catch (e:Exception) actual = '$e';
    check(actual.contains(message), 'Expected "$message", got "$actual"');
  }

  static function settings(?cutDirection:camkit.CamCutDirection,
      singleToolPrograms:Bool = false,
      ?vacuumHold:{reference:String, areaMm2:Float, holdingForceN:Float, cuttingForceN:Float, safetyFactor:Float},
      ?onionSkinDepth:Float,
      ?travelSpace:camkit.CamToolingPanels.PanelTravelSpace,
      ?tools:Array<Tool>,
      ?fixtures:Array<Fixture>,
      ?travel:TravelEnvelope,
      ?workOrigin:Vec3):PanelCamSettings return {
        chordTolerance: 0.00002,
        arcTolerance: 0.00002,
        blendTolerance: 0.00002,
        cutDirection: cutDirection ?? Climb,
        spindleSpinUpSeconds: 2,
        diameterMatchTolerance: 0.00005,
        toolMeasurementReference: "test measured tools",
        singleToolPrograms: singleToolPrograms,
        spoilboardPlane: -0.012,
        breakthroughAllowance: 0.001,
        vacuumHold: vacuumHold,
        onionSkinDepth: onionSkinDepth,
        approachClearance: 0.0005,
        drillPeckRatio: 3,
        drillPeckDepth: 0.003,
        travelSpace: travelSpace ?? MachineCoordinates,
        workOriginReference: "test machine datum",
        nominalDiameters: [{number: 1, diameter: 0.002}, {number: 2, diameter: 0.004}],
        safeZ: 0.01,
        spindleRpm: 12000,
        feed: 0.01,
        plungeFeed: 0.002,
        stepDown: 0.004,
        stepOverFraction: 0.4,
        blankMargin: 0.01,
        tools: tools ?? [new Tool(1, 0.05, 0.002, null, 0.025, 0.03),
          new Tool(2, 0.06, 0.004, null, 0.025, 0.03)],
        fixtures: fixtures ?? [],
        travel: travel ?? new TravelEnvelope(new Vec3(-0.1, -0.1, -0.1), new Vec3(1, 1, 0.1)),
        workOrigin: workOrigin ?? new Vec3(0, 0, 0),
        workholdingReference: null
      };

  static function panel():PanelPlan {
    var stock:PanelStockSpec = {
      materialSpec: "test-board",
      nominalThickness: 12,
      measuredThickness: 12,
      thicknessVariation: 0.05,
      width: 1200,
      height: 800,
      coatedFace: Both,
      allowedRotations: [0, 90],
      directionConstraint: Free
    };
    var base = PanelJoints.blank("cam-panel", 100, 80, stock, 2, 2);
    var p:PanelPlan = {
      id: base.id,
      revision: base.revision,
      stock: base.stock,
      operations: base.operations.copy(),
      minimumLigament: base.minimumLigament,
      contactFace: base.contactFace,
      contactOpenings: base.contactOpenings,
      labelSide: base.labelSide,
      labelX: 80,
      labelY: 65
    };
    p.operations.push(PanelJoints.operation("access", Pocket, PanelContours.circle(25, 35, 8), 3, 2, PositiveZ, false));
    var drillBase = PanelJoints.operation("deep-drill", Drill, PanelContours.circle(25, 35, 2), 12, 4, PositiveZ, true);
    p.operations.push({
      id: drillBase.id,
      kind: drillBase.kind,
      contour: drillBase.contour,
      side: drillBase.side,
      setupId: drillBase.setupId,
      depth: drillBase.depth,
      through: drillBase.through,
      toolDiameter: drillBase.toolDiameter,
      reliefToolDiameter: drillBase.reliefToolDiameter,
      accessVia: "access"
    });
    p.operations.push(PanelJoints.operation("inside",
      InsideProfile,
      PanelContours.circle(50, 60, 5),
      12,
      2,
      PositiveZ,
      true));
    p.operations.push(PanelJoints.operation("back-pocket",
      Pocket,
      PanelContours.circle(70, 35, 8),
      2,
      2,
      NegativeZ,
      false));
    p.operations.push(PanelJoints.operation("edge-rebate",
      Rebate,
      PanelContours.rectangle(0, 0, 100, 5),
      2,
      2,
      PositiveZ,
      false));
    return p;
  }

  static function withLabel(p:PanelPlan, labelX:Float, labelY:Float, ?id:String):PanelPlan return {
    id: id ?? p.id,
    revision: p.revision,
    stock: p.stock,
    operations: p.operations,
    minimumLigament: p.minimumLigament,
    contactFace: p.contactFace,
    contactOpenings: p.contactOpenings,
    labelSide: p.labelSide,
    labelX: labelX,
    labelY: labelY
  };

  static function withContour(op:materia.tooling.panel.PanelPlan.PanelOperation,
      contour:Array<materia.casting.CastingProfile.CastingSegment>):materia.tooling.panel.PanelPlan.PanelOperation
    return {
      id: op.id,
      kind: op.kind,
      contour: contour,
      side: op.side,
      setupId: op.setupId,
      depth: op.depth,
      through: op.through,
      toolDiameter: op.toolDiameter,
      reliefToolDiameter: op.reliefToolDiameter,
      accessVia: op.accessVia
    };

  static function withSetupId(op:materia.tooling.panel.PanelPlan.PanelOperation,
      setupId:String):materia.tooling.panel.PanelPlan.PanelOperation return {
        id: op.id,
        kind: op.kind,
        contour: op.contour,
        side: op.side,
        setupId: setupId,
        depth: op.depth,
        through: op.through,
        toolDiameter: op.toolDiameter,
        reliefToolDiameter: op.reliefToolDiameter,
        accessVia: op.accessVia
      };

  public static function run():Int {
    var p = panel(), s = settings();
    var setups = CamToolingPanels.build(p, s);
    check(setups.length == 2 && setups[0].reflectedX && !setups[1].reflectedX,
      "underside setup precedes releasing outside profile");
    var ids = [for (setup in setups) for (id in setup.operationIds) id];
    check(ids.length == p.operations.length, "one CAM call per operation, no omitted kind");
    check(ids.indexOf("access") < ids.indexOf("deep-drill"), "access pocket precedes deeper drilling");
    check(ids[ids.length - 1] == p.operations[0].id, "outside cut is last");
    var featureIds = new Map<String, Bool>();
    for (setup in setups) {
      for (op in setup.program.ops) {
        if (op is Move(_, _, _, _, span)) {
          if (span.featureRef != null) featureIds.set(span.featureRef, true);
        }
      }
    }
    for (op in p.operations) check(featureIds.exists(op.id), "CAM provenance includes " + op.id);
    var circle = p.operations.filter(o -> o.id == "access")[0], c = CamToolingPanels.contour(circle, s.chordTolerance);
    for (i in 0...c.vertices.length) {
      var a = c.vertices[i], b = c.vertices[(i + 1) % c.vertices.length];
      var radius = Math.sqrt(Math.pow((a.x + b.x) / 2 - 0.025, 2) + Math.pow((a.y + b.y) / 2 - 0.035, 2));
      check(0.008 - radius <= s.chordTolerance + 1e-12, "arc chord respects sagitta tolerance");
    }
    var mirror = CamToolingPanels.contour(circle, s.chordTolerance, true, 0, 0, 100, 0.01);
    check(Math.abs(mirror.vertices[0].x - (0.1 - c.vertices[0].x + 0.01)) < 1e-12,
      "negative-face XY reflection and blank margin");
    check(c.signedArea * mirror.signedArea < 0, "reflection preserves orientation explicitly");
    var code = CncWriter.write(setups[1].program,
      new CncController(cnckit.CncDialect.LinuxCnc, setups[1].program.tools),
      s.travel);
    var relieved = PanelJoints.blank("matched-relief", 100, 80, p.stock, 2, 2);
    relieved.operations.push(PanelJoints.operation("relieved",
      InsideProfile,
      PanelContours.relievedRectangle(30, 20, 30, 14, 1),
      12,
      2,
      PositiveZ,
      true,
      2));
    var reliefSetups = CamToolingPanels.build(relieved, s);
    for (segment in relieved.operations[1].contour) {
      if (segment.center != null) {
        var center = segment.center, min = Math.POSITIVE_INFINITY;
        var x = center.x * 0.001 + s.blankMargin, y = center.y * 0.001 + s.blankMargin;
        for (op in reliefSetups[0].program.ops) {
          switch op {
            case Move(Cut, geometry, _, _, span), Move(Plunge, geometry, _, _, span):
              if (span.featureRef == "relieved") {
                var a = GeometryTools.pointAt(geometry, 0),
                  b = GeometryTools.pointAt(geometry,
                    GeometryTools.length(geometry));
                var dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy;
                var t = length == 0 ? 0 : Math.max(0, Math.min(1, ((x - a.x) * dx + (y - a.y) * dy) / length));
                min = Math.min(min, Math.sqrt(Math.pow(x - a.x - t * dx, 2) + Math.pow(y - a.y - t * dy, 2)));
              }
            case _:
          }
        }
        check(min < 1e-7, "matched-radius relief reaches its tool-centre lobe, without dropping the corner");
      }
    }
    var inside = p.operations.filter(o -> o.id == "inside")[0];
    var boundary = camkit.CamExactBoundary.offset(CamToolingPanels.contour(inside, s.chordTolerance),
      0.001,
      -0.012,
      false);
    for (edge in boundary) {
      var a = GeometryTools.pointAt(edge, 0);
      check(Math.abs(Math.sqrt(Math.pow(a.x - 0.05, 2) + Math.pow(a.y - 0.06, 2)) - 0.004) < 1e-7,
        "inside offset applies actual cutter radius exactly once");
    }
    check(code.contains("G21") && code.contains("G54"), "LinuxCNC uses mm and explicit setup");
    var lines = code.split("\n");
    var firstRapid = lines.filter(line -> line.startsWith("G0 "))[0];
    check(firstRapid == "G0 Z10", "first physical move is Z-only to safe height");
    var changes = 0;
    for (index in 0...lines.length) {
      if (lines[index].endsWith(" M6")) {
        changes++;
        check(lines[index + 2].startsWith("G43 H"),
          "every measured tool change immediately applies H offset");
      }
      if (lines[index].endsWith(" M3")) {
        check(lines[index + 1] == "G4 P2",
          "spindle starts have declared spin-up dwell");
      }
    }
    check(changes == 3, "tool grouping preserves access and outside-last with three necessary tool loads");
    check(code.contains("G64 P0.02") && code.contains("G49\nM2"),
      "blended machining and length cancellation are explicit");
    for (index in 0...c.vertices.length) {
      check(Math.abs(mirror.vertices[index].x - (0.1 - c.vertices[index].x + 0.01)) < 1e-12
        && Math.abs(mirror.vertices[index].y - c.vertices[index].y - 0.01) < 1e-12,
        "full contour reflection includes vertex " + index);
    }
    function area(program:toolpathkit.path.ToolpathProgram, feature:String):Float {
      var sum = 0.0;
      for (op in program.ops) {
        switch (op) {
          case Move(Cut, g, _, _, span) if (span.featureRef == feature):
            var a = GeometryTools.pointAt(g, 0);
            for (j in 1...17) {
              var length = GeometryTools.length(g);
              var b = GeometryTools.pointAt(g, j == 16 ? length : length * j / 16);
              sum += a.x * b.y - b.x * a.y;
              a = b;
            }
          case _:
        }
      }
      return sum;
    }
    check(area(setups[1].program, p.operations[0].id) < 0 && area(setups[1].program, "inside") > 0,
      "climb outside is clockwise and climb inside counterclockwise");
    var conventional = settings(cutDirection: Conventional);
    var conventionalPrograms = CamToolingPanels.build(p, conventional);
    check(area(conventionalPrograms[1].program,
      p.operations[0].id) > 0 && area(conventionalPrograms[1].program, "inside") < 0,
      "conventional cutting reverses both material sides");
    var extended = CamToolingPanels.openRebate(p.operations.filter(op -> op.id == "edge-rebate")[0],
      PanelContours.outside(p),
      1);
    check(materia.casting.CastingProfileGeometry.bounds(extended.contour).x == -1,
      "square rebate's open side extends one cutter radius outside finished outline");
    for (op in setups[1].program.ops) {
      switch (op) {
        case Move(Cut, g, _, _, span) if (span.featureRef == p.operations[0].id):
          for (fraction in [0.0, 0.5, 1.0]) {
            var q = GeometryTools.pointAt(g, GeometryTools.length(g) * fraction);
            var dx = Math.max(0, Math.max(0.01 - q.x, q.x - 0.11)), dy = Math.max(0, Math.max(0.01 - q.y, q.y - 0.09));
            check(Math.abs(Math.sqrt(dx * dx + dy * dy) - 0.001) < s.arcTolerance * 2,
              "outside profile compensates actual cutter radius once");
          }
        case _:
      }
    }
    for (corner in [
      new Vec3(0.01, 0.01, 0),
      new Vec3(0.11, 0.01, 0),
      new Vec3(0.01, 0.015, 0),
      new Vec3(0.11, 0.015, 0)
    ]) {
      var closest = Math.POSITIVE_INFINITY;
      for (op in setups[1].program.ops) {
        switch (op) {
          case Move(Cut, g, _, _, span) if (span.featureRef == "edge-rebate"):
            var length = GeometryTools.length(g), a = GeometryTools.pointAt(g, 0);
            if (a.z > -0.002 + 1e-9) continue;
            for (j in 1...33) {
              var b = GeometryTools.pointAt(g, j == 32 ? length : length * j / 32), dx = b.x - a.x, dy = b.y - a.y;
              var square = dx * dx + dy * dy,
                t = square == 0 ? 0 : Math.max(0,
                  Math.min(1, ((corner.x - a.x) * dx + (corner.y - a.y) * dy) / square));
              closest = Math.min(closest,
                Math.sqrt(Math.pow(corner.x - a.x - t * dx, 2) + Math.pow(corner.y - a.y - t * dy, 2)));
              a = b;
            }
          case _:
        }
      }
      check(closest <= 0.001 + s.arcTolerance,
        "square rebate cutter sweep reaches the original outline corner without a lip");
    }
    var measured = settings(tools: [
      new Tool(1, 0.05, 0.00196, null, 0.025, 0.03),
      new Tool(2, 0.06, 0.004, null, 0.025, 0.03)
    ]);
    var measuredBlank = PanelJoints.blank("measured-diameter", 100, 80, p.stock, 2, 2);
    var measuredProgram = CamToolingPanels.build(measuredBlank, measured)[0].program, left = Math.POSITIVE_INFINITY;
    for (op in measuredProgram.ops) {
      if (op is Move(Cut, g, _, _, _)) {
        left = Math.min(left, GeometryTools.pointAt(g, 0).x);
      }
    }
    check(Math.abs(left - (0.01 - 0.00196 / 2)) < 1e-8,
      "actual measured diameter supplies compensation while nominal diameter selects the tool");
    measured = settings(tools: [
      new Tool(1, 0.05, 0.0022, null, 0.025, 0.03),
      new Tool(2, 0.06, 0.004, null, 0.025, 0.03)
    ]);
    rejects(() -> CamToolingPanels.build(measuredBlank, measured), "matching tolerance");
    var machineTravel = settings(workOrigin: new Vec3(1, 0, 0));
    rejects(() -> CamToolingPanels.build(p, machineTravel), "travel");
    var outsideRelief = PanelJoints.blank("outside-relief", 100, 80, p.stock, 2, 2);
    outsideRelief.operations[0] = withContour(outsideRelief.operations[0], PanelContours.relievedPolygon([
      {x: 0, y: 0},
      {x: 100, y: 0},
      {x: 100, y: 80},
      {x: 60, y: 80},
      {x: 60, y: 60},
      {x: 40, y: 60},
      {x: 40, y: 80},
      {x: 0, y: 80}
    ],
      1));
    outsideRelief = withLabel(outsideRelief, 20, 60);
    var reliefProgram = CamToolingPanels.build(outsideRelief, s)[0].program;
    for (edge in outsideRelief.operations[0].contour) {
      if (edge.center != null && edge.sweep < 0) {
        var center = edge.center, found = false;
        for (op in reliefProgram.ops) {
          if (op is Move(Plunge, g, _, _, _)) {
            var q = GeometryTools.pointAt(g, GeometryTools.length(g));
            if (Math.abs(q.x - center.x * 0.001 - 0.01) + Math.abs(q.y - center.y * 0.001 - 0.01) < 1e-10) found = true;
          }
        }
        check(found, "outside concave relief retains its verified cutter-centre entry");
      }
    }
    var negative = setups[1].program.ops.copy();
    for (index in 0...negative.length) {
      if (negative[index] is Move(Cut, _, feed, tolerance, span)) {
        negative[index] = Move(Cut,
          Line(new Vec3(0.02, 0.02, -0.014), new Vec3(0.03, 0.02, -0.014)),
          feed,
          tolerance,
          span);
        break;
      }
    }
    rejects(() -> setups[1].setup.validate(negative, setups[1].program.tools),
      "below stock bottom/spoilboard allowance");
    var unknown = settings(tools: [new Tool(1, 0, 0.002, null, 0.025, 0.03), new Tool(2, 0, 0.004, null, 0.025, 0.03)]);
    rejects(() -> CamToolingPanels.build(p, unknown), "multi-tool programs require measured");
    unknown = settings(singleToolPrograms: true,
      tools: [new Tool(1, 0, 0.002, null, 0.025, 0.03), new Tool(2, 0, 0.004, null, 0.025, 0.03)]);
    for (batch in CamToolingPanels.build(p, unknown)) {
      var toolIds = new Map<Int, Bool>();
      for (op in batch.program.ops) {
        if (op is ToolChange(number, _)) {
          toolIds.set(number, true);
        }
      }
      check([for (id in toolIds.keys()) id].length == 1 && batch.readinessPending.length > 0,
        "unmeasured tools are only exported as pending single-tool programs");
    }
    var touchOff = settings(singleToolPrograms: true,
      onionSkinDepth: 0.0005,
      tools: [new Tool(1, 0, 0.002, null, 0.025, 0.03), new Tool(2, 0, 0.004, null, 0.025, 0.03)]);
    var skin = false, removed = false, pecks = 0;
    for (batch in CamToolingPanels.build(p, touchOff)) {
      var text = CncWriter.write(batch.program, new CncController(cnckit.CncDialect.LinuxCnc, batch.program.tools));
      check(text.contains("touch off Z with this tool; no length offset")
        && !text.contains("G43") && text.contains("G49"),
        "shipped single-tool touch-off route declares G49 and no length offset");
      check(text.contains(" measured ") && text.contains(", flat)"),
        "tool changes describe nominal/measured diameter and cutter shape");
      for (op in batch.program.ops) {
        switch op {
          case Move(Cut, g, _, _, span) if (span.featureRef == "outline"):
            var point = GeometryTools.pointAt(g, GeometryTools.length(g));
            if (Math.abs(point.z + 0.0115) < 1e-10) skin = true;
            if (Math.abs(point.z + 0.013) < 1e-10) removed = true;
          case Move(Plunge, _, _, _, span) if (span.featureRef == "deep-drill"):
            pecks++;
          case _:
        }
      }
    }
    check(skin && removed, "onion skin is left before a separate final removal pass");
    check(pecks >= 5, "deep drilling uses explicit pecks beyond the declared depth/diameter ratio");
    var blindStock = setups[0].setup.stock ?? throw new Exception("Missing blind setup stock");
    check(blindStock.breakthroughAllowance == 0, "blind-only setup receives no spoilboard breakthrough allowance");
    var invalidVacuum = settings(vacuumHold: {
      reference: "bare capacity",
      areaMm2: 100,
      holdingForceN: 10,
      cuttingForceN: 20,
      safetyFactor: 2
    });
    rejects(() -> CamToolingPanels.build(p, invalidVacuum), "holding force is inadequate");
    var invalidVacuumArea = settings(vacuumHold: {
      reference: "bare capacity",
      areaMm2: 0,
      holdingForceN: 100,
      cuttingForceN: 20,
      safetyFactor: 2
    });
    rejects(() -> CamToolingPanels.build(p, invalidVacuumArea), "Invalid vacuum capacity");
    var l = new camkit.CamContour([
      new Vec3(0, 0, 0),
      new Vec3(0.03, 0, 0),
      new Vec3(0.03, 0.01, 0),
      new Vec3(0.01, 0.01, 0),
      new Vec3(0.01, 0.03, 0),
      new Vec3(0, 0.03, 0)
    ]);
    for (direction in [camkit.CamCutDirection.Climb, camkit.CamCutDirection.Conventional]) {
      var raster = new camkit.CamJob(0.01, 12000, null, 0, 0, 0, false, direction, 0.0005).pocket(l,
        new Tool(1, 0, 0.002),
        -0.001,
        0.01,
        0.0008).finish();
      var localLinks = 0, oriented = 0;
      for (op in raster.ops) {
        if (op is Move(Cut, Line(a, b), _, _, _)) {
          if (Math.abs(a.z - 0.0005) < 1e-9 && Math.abs(b.z - 0.0005) < 1e-9) localLinks++;
          if (Math.abs(a.z + 0.001) < 1e-9 && Math.abs(b.z + 0.001) < 1e-9 && Math.abs(a.y - b.y) < 1e-9) {
            if (oriented == 0) {
              check(direction == camkit.CamCutDirection.Climb ? b.x > a.x : b.x < a.x,
                "first raster clearing pass follows declared direction");
            }
            oriented++;
          }
        }
      }
      check(localLinks > 0 && oriented > 0,
        "adjacent raster passes link over the cleared layer without safe-Z retractions");
    }
    var qualified = settings(vacuumHold: {
      reference: "fixture-only vacuum test",
      areaMm2: 10000,
      holdingForceN: 200,
      cuttingForceN: 50,
      safetyFactor: 2
    },
      fixtures: [new Fixture("declared-vacuum-base", 0.5, 0.51, 0.5, 0.51, -0.02, 0.005)]);
    check(!CamToolingPanels.build(p, qualified).any(batch -> batch.readinessPending.length > 0),
      "declared machine coordinates, measured tools, fixtures and vacuum satisfy CAM declaration checks");
    var qualifiedWork = settings(vacuumHold: {
      reference: "fixture-only vacuum test",
      areaMm2: 10000,
      holdingForceN: 200,
      cuttingForceN: 50,
      safetyFactor: 2
    },
      travelSpace: WorkCoordinates,
      fixtures: [new Fixture("declared-vacuum-base", 0.5, 0.51, 0.5, 0.51, -0.02, 0.005)]);
    check(!CamToolingPanels.build(p, qualifiedWork).any(batch -> batch.readinessPending.length == 0),
      "work-coordinate travel never receives a passing CAM qualification");
    var repeated = CamToolingPanels.build(p, s);
    check(CncWriter.write(repeated[1].program,
      new CncController(cnckit.CncDialect.LinuxCnc, repeated[1].program.tools),
      s.travel) == code,
      "repeated CAM generation stable");
    for (kind in [InsideProfile, Pocket]) {
      var point = PanelJoints.blank("point-centreline", 100, 80, p.stock, 2, 2);
      point.operations.push(PanelJoints.operation("point-hole",
        kind,
        PanelContours.circle(25, 35, 1),
        kind == Pocket ? 3 : 12,
        2,
        PositiveZ,
        kind != Pocket));
      var built = CamToolingPanels.build(point, s), found = false;
      for (op in built[0].program.ops) {
        if (op is Move(Plunge, geometry, _, _, span)) {
          if (span.featureRef == "point-hole") {
            var end = GeometryTools.pointAt(geometry, GeometryTools.length(geometry));
            if (Math.abs(end.x - 0.035) + Math.abs(end.y - 0.045) + Math.abs(end.z + (kind
              == Pocket ? 0.003 : 0.013)) < 1e-10) {
              found = true;
            }
          }
        }
      }
      check(found, "cutter-sized circle uses its verified point centreline for " + kind);
    }
    var long = withLabel(panel(), panel().labelX, panel().labelY, id: "panel".padStart(128, "p"));
    for (i in 0...long.operations.length) {
      var op = long.operations[i];
      long.operations[i] = withSetupId(op, (op.side == PositiveZ ? "front" : "back").padStart(128, "s"));
    }
    var bounded = CamToolingPanels.build(long, s);
    check(bounded[0].id.byteLength() <= 128 && bounded[1].id.byteLength() <= 128 && bounded[0].id != bounded[1].id,
      "derived CAM IDs stay bounded and unique");
    s = settings(tools: [new Tool(1, 0, 0.002, null, 0.025, 0.03), new Tool(1, 0, 0.004, null, 0.025, 0.03)]);
    rejects(() -> CamToolingPanels.build(p, s), "numbers must be unique");
    s = settings(tools: [new Tool(3, 0, 0.003, null, 0.025, 0.03), new Tool(2, 0, 0.004, null, 0.025, 0.03)]);
    rejects(() -> CamToolingPanels.build(p, s), "matching tolerance");
    s = settings(fixtures: [new Fixture("blocked-pocket", 0.02, 0.05, 0.03, 0.06, -0.012, 0.005)]);
    rejects(() -> CamToolingPanels.build(p, s), "fixture");
    s = settings(travel: new TravelEnvelope(new Vec3(-0.1, -0.1, -0.1), new Vec3(0.03, 0.03, 0.1)));
    rejects(() -> CamToolingPanels.build(p, s), "travel");
    s = settings();
    var bad = panel();
    var shortTool = new Tool(1, 0.05, 0.002, null, 0.003, 0.03);
    rejects(() -> new camkit.CamJob(0.01, 12000).profile(CamToolingPanels.contour(bad.operations[0], 0.00002),
      shortTool,
      -0.012,
      0.01),
      "CAM depth exceeds flute length");
    rejects(() -> CamToolingPanels.contour(circle, 0), "positive chord tolerance");
    println('CamToolingPanelTests: $assertions assertions passed');
    return assertions;
  }
}
