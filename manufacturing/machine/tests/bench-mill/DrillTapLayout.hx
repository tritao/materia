import DrillTapTooling.DrillTapTool;
import DrillTapTooling.DrillTapToolPart;
import ReferenceHousing.HousingFeature;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentValues;
import materia.machine.milling.Bt30Cartridge;
import materia.machine.milling.MillCapacityLayout;
import materia.machine.milling.MillDirectSpindle;
import materia.machine.milling.MillGuidedXDrive;
import materia.machine.milling.MillIndexer;
import materia.machine.milling.MillIndexerPart;
import materia.machine.milling.MillIndexerSpec;
import materia.machine.milling.MillPowerDrawbarPart;
import materia.machine.milling.MillSupportedScrewDrive;

/** Where one tool has to be for one feature, at the feature's index angle (heights above the table top, mm). */
typedef ToolReach = {
  var feature:HousingFeature;
  var tool:DrillTapTool;
  var index:Float;
  /** Tool axis point on the feature's entry surface, part frame. */
  var axisPoint:Vector;
  /** Tool tip, part frame. */
  var tip:Vector;
  var tipHeight:Float;
  /** Gauge line to table top this cut needs. */
  var gauge:Float;
  /** Table X of the tool axis, from the table centre. */
  var tableX:Float;
}

/** The drill-tap configuration (DRILL_TAP_PLAN.md DT2): the Compact VMC travel with its Z stack set by the 4th axis,
 * the reference housing's two setups and the real tool lengths.
 *
 * - The 4th axis bolts to the table's -X end on a T-slot, A along X. Its body top, the faceplate and chuck, the Op 1 bar
 *   and the Op 2 bracket set the stack top; the lowest gauge line sits one 10 mm step above it with clearance.
 * - Z keeps 380 mm of working travel and adds the BT30 pull-out above it for the turret exchange (DT-D4).
 * - The head carries the direct-drive BT30 package (DT-D2, DT4); Z runs on the DT3 SFS 31 x 32 drive in BK25/BF25.
 * - Op 1 grips the bar end in the chuck with the tailstock centre in the other end. Op 2 grips a bracket with the same
 *   90 mm square shank in the same jaws, so the cobot alternates the operations without a jaw change (DT7 details it).
 */
class DrillTapLayout {
  public static inline final CLEARANCE:Float = 10;
  /* The drive cabinet's centre on the floor (DT8): beside the enclosure's left wall, toward the operator side. The
	 * enclosure study checks it stands outside the enclosure. */
  /** The axes' controllers (requirements.json): 30 m/min rapids at 5 m/s², the duty the drives are sized for (DT2). */
  public static inline final RAPID_MM_MIN:Float = 30000;
  public static inline final ACCELERATION:Float = 5;
  public static inline final CABINET_X:Float = -1400;
  public static inline final CABINET_Y:Float = -400;
  /** The axis servos' amplifier: Leadshine's EtherCAT drive for 220 V-class motors (DT-D6). */
  public static inline final AMPLIFIER:String = "LEADSHINE-EL7-EC1500N";

  /** The drive cabinet's body (DT8): wall-standing, five DIN rows. */
  public static function cabinetValues():ComponentValues
    return ComponentValues().setNumber("width", 800).setNumber("depth", 300).setNumber("height",
      1200).setInteger("dinRows", 5);

  /** The cabinet on the floor, turned so its door faces the operator (-Y). */
  public static function cabinetPose():AssemblyFrame return F.fromRotationMatrix(CABINET_X, CABINET_Y, 0, [
    -1,
    0,
    0,
    0,
    -1,
    0,
    0,
    0,
    1
  ]);
  public static inline final SLOT_PITCH:Float = 40;
  public static inline final TURRET_POCKETS:Int = 21;
  /** Turret pivot from the spindle axis: beyond the column side, 210 mm in front of its face. */
  public static inline final TURRET_PIVOT_X:Float = 305;
  public static inline final TURRET_PIVOT_Y:Float = 200;
  /** Op 2 bracket: base flange, gap to the drum, leg on the front register (DT7 replaces this with its component). */
  public static inline final BRACKET_BASE:Float = 20;
  public static inline final BRACKET_GAP:Float = 5;
  public static inline final BRACKET_LEG:Float = 25;
  public static inline final BRACKET_WIDTH:Float = 80;
  /** Base flange half-width about the stem axis. */
  public static inline final BRACKET_FLANGE:Float = 60;
  /** Tool-to-bracket clearance kept beside the link-hole holders. */
  public static inline final TOOL_CLEARANCE:Float = 2;

  public final housing:ReferenceHousing;
  public final tooling:DrillTapTooling;
  public final indexer:MillIndexerSpec;
  /** Faceplate front face to the setup's part centre, along A. */
  public final op1Along:Float;
  public final op2Along:Float;
  public final tailstockSpan:Float;
  /** Part-frame Y where the Op 2 leg stops: the widest link-hole holder plus clearance beside the link row. */
  public final bracketLegEnd:Float;
  public final op1Swing:Float;
  public final op2Swing:Float;
  public final bodyTop:Float;
  public final tailstockTop:Float;
  public final stackTop:Float;
  public final noseMin:Float;
  /** Gauge line to the pull-stud end of the BT30 holder. */
  public final shankLength:Float;
  public final toolChangeHeight:Float;
  public final spindle:MillDirectSpindle;
  /** X drive under the table (DT3b); its servo flange sets the table riser. */
  public final xDrive:MillSupportedScrewDrive;
  /** Y drive in a trough down the base (DT3b). */
  public final yDrive:MillSupportedScrewDrive;
  /** Turret pivot from the spindle axis (X, Y) and its recipe inputs; the pocket plane is the top of the working stroke. */
  public final turretPivotX:Float;
  public final turretPivotY:Float;
  /** Pocket circle: the pockets beside the exchange keep their BT30 shanks clear of the cartridge's nose flange. */
  public final turretPitch:Float;
  public final turret:ComponentValues;
  public final capacity:MillCapacityLayout;
  /** Faceplate front face and A axis on the table, from the table centre. */
  public final faceplateX:Float;
  public final axisY:Float;

  public function new(?indexerValues:ComponentValues) {
    housing = ReferenceHousing();
    tooling = DrillTapTooling();
    indexer = MillIndexerSpec(indexerValues);
    final h = indexer.number("centreHeight");
    final chuck = indexer.number("chuckLength");
    op1Along = chuck - ReferenceHousing.GRIP + ReferenceHousing.BAR_LENGTH / 2;
    op2Along = chuck + BRACKET_BASE + BRACKET_GAP + ReferenceHousing.RADIUS;
    tailstockSpan = chuck - ReferenceHousing.GRIP + ReferenceHousing.BAR_LENGTH;
    var widest = 0.0;
    for (feature in housing.featuresIn("op2")) {
      if (feature.kind != "tab removal") {
        for (tool in tooling.toolsFor(feature)) widest = Math.max(widest, tool.holderDiameter / 2);
      }
    }
    bracketLegEnd = ReferenceHousing.LINK_ROW + widest + TOOL_CLEARANCE;
    if (bracketLegEnd >= 0) throw "Link-hole holders leave no bracket leg on the front register";
    final bar = ReferenceHousing.stock();
    final inProcess = buildInProcessPart(housing);
    final bracket = buildBracketGeometry(bracketLegEnd);
    op1Swing = computeSwing(bar, partFrameFrom(housing, op1Along, indexer, "op1", 0), indexer.number("centreHeight"));
    op2Swing = Math.max(computeSwing(inProcess,
      partFrameFrom(housing, op2Along, indexer, "op2", 0),
      indexer.number("centreHeight")),
      computeSwing(bracket,
      partFrameFrom(housing, op2Along, indexer, "op2", 0),
      indexer.number("centreHeight")));
    PosedParts.closeAll([bar, inProcess, bracket]);
    bodyTop = computeTop(indexer, "body");
    tailstockTop = computeTop(indexer, "tailstock");
    stackTop = Math.max(Math.max(bodyTop, tailstockTop),
      h + Math.max(indexer.rotatingRadius(), Math.max(op1Swing, op2Swing)));
    noseMin = Math.floor((stackTop + CLEARANCE) / 10) * 10 + 10;
    final holder = MillPowerDrawbarPart(ComponentValues().setToken("role", "holder")).geometry();
    final stud = MillPowerDrawbarPart(ComponentValues().setToken("role", "pullStud")).geometry();
    shankLength = Math.max(PosedParts.boxOf(holder).maxZ, PosedParts.boxOf(stud).maxZ);
    PosedParts.closeAll([holder, stud]);
    toolChangeHeight = Math.ceil((shankLength + CLEARANCE) / 10) * 10;
    spindle = MillDirectSpindle();
    xDrive = MillSupportedScrewDrive.sfs3232X();
    yDrive = MillSupportedScrewDrive.sfs3232Y();
    final yTravel = 300.0;
    final zTravel = 380.0;
    capacity = MillCapacityLayout(400, yTravel, zTravel, {
      spindle: spindle,
      fixtureHeight: stackTop,
      noseMin: noseMin,
      toolChangeHeight: toolChangeHeight,
      zDrive: MillSupportedScrewDrive.sfs3232(),
      counterbalance: {bore: 50, rod: 20},
      axisMotion: {velocity: RAPID_MM_MIN / 60, acceleration: ACCELERATION * 1000},
      riserHeight: MillGuidedXDrive.riserFor(xDrive, MillCapacityLayout.carriage()),
      yDrive: yDrive,
      // The Y and upper Z way covers fold into these.
      yFrontReserve: materia.machine.enclosure.cover.BellowsCover.shortestGap(yTravel),
      zTopGap: materia.machine.enclosure.cover.BellowsCover.shortestGap(zTravel + toolChangeHeight)
    });
    // The turret disc swings in beside the head's front, pocket 0 on the spindle; the pivot sits beyond the column side.
    final nose = Bt30Cartridge().geometry();
    final flange = PosedParts.boxOf(nose).maxX;
    nose.close();
    final chord = flange + DrillTapToolPart.TAPER_RADIUS + TOOL_CLEARANCE;
    turretPitch = Math.ceil(chord / (2 * Math.sin(Math.PI / TURRET_POCKETS)) / 5) * 5;
    turretPivotX = TURRET_PIVOT_X;
    turretPivotY = TURRET_PIVOT_Y;
    final column = capacity.frame.columnWidth / 2;
    final face = capacity.spindleY + turretPivotY;
    if (turretPivotX <= column
      || face >= 0) {
      throw "Turret pivot must stand beyond the column side, in front of its face";
    }
    turret = ComponentValues().setNumber("pitchRadius", turretPitch).setInteger("pockets",
      TURRET_POCKETS).setNumber("spindleX", -turretPivotX)
      .setNumber("spindleY", -turretPivotY).setNumber("bracketReachX", turretPivotX - column).setNumber("bracketReachY",
      -face + 60);
    faceplateX = -capacity.tableWidth / 2 + CLEARANCE + indexer.number("bodyLength") + indexer.number("faceThickness");
    final front = indexer.number("bodyWidth") / 2 + indexer.number("motorWidth");
    final rear = indexer.number("bodyWidth") / 2;
    var slot:Null<Float> = null;
    for (k in [0, 1, -1, 2, -2]) {
      if (slot == null && k * SLOT_PITCH - front >= -capacity.tableDepth / 2
        && k * SLOT_PITCH + rear <= capacity.tableDepth / 2) {
        slot = k * SLOT_PITCH;
      }
    }
    if (slot == null) throw "The 4th axis body does not fit across the table on any slot";
    axisY = slot;
    if (faceplateX + tailstockSpan + MillIndexerPart.QUILL_REACH + indexer.number("tailstockLength")
      > capacity.tableWidth / 2) {
      throw "The tailstock does not fit on the table behind the Op 1 bar";
    }
  }

  static function computeTop(indexer:MillIndexerSpec, role:String):Float {
    final part = MillIndexerPart(indexer.values().setToken("role", role)).geometry();
    final z = PosedParts.boxOf(part).maxZ;
    part.close();
    return z;
  }

  function top(role:String):Float return computeTop(indexer, role);

  public function along(setup:String):Float return setup == "op1" ? op1Along : op2Along;

  static function partFrameFrom(housing:ReferenceHousing,
      alongDist:Float,
      indexer:MillIndexerSpec,
      setup:String,
      degrees:Float):AssemblyFrame {
    final s = housing.setup(setup);
    final a = degrees * Math.PI / 180;
    final w = s.axis;
    final d = s.zero.scale(Math.cos(a)).add(w.cross(s.zero).scale(Math.sin(a)));
    final y = d.cross(w);
    final r = [w.x, w.y, w.z, y.x, y.y, y.z, d.x, d.y, d.z];
    final c = s.centre;
    return F.fromRotationMatrix(alongDist - (r[0] * c.x + r[1] * c.y + r[2] * c.z),
      -(r[3] * c.x + r[4] * c.y + r[5] * c.z),
      indexer.number("centreHeight") - (r[6] * c.x + r[7] * c.y + r[8] * c.z), r);
  }

  /** Part frame to the indexer frame (origin on the mounting face below the faceplate front face, A along X) with
   * `setup` indexed to `degrees`: the setup's index direction points up, at the spindle. */
  public function partFrame(setup:String, degrees:Float):AssemblyFrame
    return partFrameFrom(housing, along(setup), indexer, setup, degrees);

  static function computeSwing(part:Part, frame:AssemblyFrame, h:Float):Float {
    final posed = PosedParts.moved(part, frame);
    final box = PosedParts.boxOf(posed);
    posed.close();
    final y = Math.max(Math.abs(box.minY), Math.abs(box.maxY));
    final z = Math.max(Math.abs(box.minZ - h), Math.abs(box.maxZ - h));
    return Math.sqrt(y * y + z * z);
  }

  /** Largest radius about A swept by `part` (part frame) in `setup`: bounding-box corner, so conservative. */
  function swing(part:Part, setup:String):Float
    return computeSwing(part, partFrame(setup, 0), indexer.number("centreHeight"));

  static function buildInProcessPart(housing:ReferenceHousing):Part {
    final body = housing.geometry();
    final tabs = ReferenceHousing.tabs();
    defer {
      body.close();
      tabs.close();
    }
    return Part.fuseAll([body, tabs]);
  }

  /** The part between operations: finished housing with the bar-end tabs (part frame). */
  public function inProcessPart():Part return buildInProcessPart(housing);

  static function buildBracketGeometry(legEnd:Float):Part {
    final r = ReferenceHousing.RADIUS;
    final front = ReferenceHousing.FRONT;
    final base = r + BRACKET_GAP;
    final half = ReferenceHousing.BAR / 2;
    final flange = BRACKET_FLANGE;
    return materia.machine.component.PartRecordings.evaluate(b -> b.unionAll([
      b.boxBetween(-half, half, base + BRACKET_BASE - 1, base + BRACKET_BASE + ReferenceHousing.GRIP, -half, half),
      b.boxBetween(-flange, flange, base, base + BRACKET_BASE, -half, front + BRACKET_LEG),
      b.boxBetween(-BRACKET_WIDTH / 2, BRACKET_WIDTH / 2, legEnd, base, front, front + BRACKET_LEG),
      b.cylinderZ(ReferenceHousing.PILOT_RADIUS, front - 3.4, front + 0.1)
    ]));
  }

  /** Op 2 bracket, part frame: square shank in the chuck jaws, base flange, leg with a spigot in the front register. */
  public function bracketGeometry():Part return buildBracketGeometry(bracketLegEnd);

  /** Workholding solids around `setup` at `degrees`, posed in the part frame. Rotating members follow the part. */
  public function workholding(setup:String, degrees:Float):Array<{id:String, part:Part}> {
    final h = indexer.number("centreHeight"), out:Array<{id:String, part:Part}> = [], cache = PosedParts();
    defer cache.close();
    final toPart = F.inverse(partFrame(setup, degrees)), rotating = F.inverse(partFrame(setup, 0));
    function add(id:String, role:String, pose:AssemblyFrame):Void {
      final part = MillIndexerPart(indexer.values().setToken("role", role).setNumber("grip",
        ReferenceHousing.BAR / 2));
      out.push({id: id, part: cache.posed(part, pose)});
    }
    add("body", "body", toPart);
    add("tailstock", "tailstock", F.compose(toPart, F.translation(tailstockSpan, 0, 0)));
    add("faceplate", "faceplate", F.compose(rotating, F.translation(0, 0, h)));
    add("chuck", "chuck", F.compose(rotating, F.translation(0, 0, h)));
    for (i in 0...4) {
      add('jaw$i', "jaw", F.compose(rotating,
        F.compose(F.translation(0, 0, h), MillIndexer.jawFrame(indexer, i, ReferenceHousing.BAR / 2))));
    }
    if (setup == "op2") out.push({id: "bracket", part: bracketGeometry()});
    return out;
  }

  /** Every tool on every feature at its index angle. */
  public function reaches():Array<ToolReach> {
    final out:Array<ToolReach> = [];
    for (feature in housing.features) {
      final setup = housing.setup(feature.setup);
      final index:Null<Float> = setup.index(feature.approach);
      if (index == null) throw '${feature.id} lies off its rotary plane';
      final degrees:Float = index;
      for (tool in tooling.toolsFor(feature)) {
        final n = feature.approach;
        var axisPoint = feature.entry;
        if (feature.kind == "contour") {
          final radial = axisPoint.subtract(n.scale(axisPoint.dot(n))).normalized();
          axisPoint = axisPoint.add(radial.scale(tool.diameter / 2));
        }
        // Contours run down to the plane through A (the other half comes from the opposite index), the junction
        // blend down the drum's flank as far as the ball works it; the rest stop at their section depth.
        final above = axisPoint.subtract(setup.centre).dot(n);
        final r = ReferenceHousing.RADIUS;
        final reach = DrillTapGuides.junctionReach();
        final drop = switch feature.kind {
          case "contour": above;
          case "blend": r - Math.sqrt(r * r - reach * reach);
          case _: feature.depth();
        };
        final tip = axisPoint.subtract(n.scale(drop));
        final frame = partFrame(feature.setup, degrees);
        final placed = F.transformPoint(frame, tip.x, tip.y, tip.z);
        out.push({
          feature: feature,
          tool: tool,
          index: degrees,
          axisPoint: axisPoint,
          tip: tip,
          tipHeight: placed.z,
          gauge: placed.z + tool.length,
          tableX: faceplateX + placed.x
        });
      }
    }
    return out;
  }
}
