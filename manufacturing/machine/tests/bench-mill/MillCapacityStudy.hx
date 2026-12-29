import materia.machine.milling.MillCapacityLayout;
import materia.machine.milling.MillDrawbarLayout;
import materia.machine.milling.MillGuidedXYStage;
import materia.machine.milling.MillPanel;
import materia.machine.milling.MillSpindleIntegrity;
import materia.machine.milling.MillZAxis;
import materia.machine.milling.MillZAxisIntegrity;
import materia.machine.milling.MillZHead;
import materia.machine.milling.MillingComponents;
import materia.machine.motion.HgReferenceData;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.LinearRailSystem;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.PosedParts.PartBox;
import materia.machine.component.ComponentRegistry;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;

/** What a capacity study carries on its table (workholding and workpiece, moving with the table), the spindle tooling
 * (spindle-local ids) allowed to enter it (tool and holder clearance to the work belongs to the toolpath), and pairs
 * whose swept boxes overlap by design (a nut on its screw, a bracket running in a casting trough): the caller checks
 * those with exact geometry instead.
 */
typedef CapacityWork = {carried:(String) -> Bool, tooling:Array<String>, ?exact:Array<{moving:String, on:String}>};

/** Separate capacity study. Shares the detailed cross-slide geometry with Small.
 * The shared Z axis is complete geometry with provisional drive sizing; XY drives are not fitted.
 */
class MillCapacityStudy {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float,
      b:Float, label:String):Void check(Math.abs(a - b) < 1e-5, label + ": " + a + " vs " + b);

  /** `fit` adds drives to the cross-slide before it joins the mill. */
  public static function build(l:MillCapacityLayout,
      fixtureEnvelope:Bool = true,
      ?fit:(MillGuidedXYStage) -> Void):MachineAssembly {
    final z = l.zLayout();
    final frame = BenchMillFrame.create(l.frame, z);
    final xy = MillGuidedXYStage(l.guidedXY());
    if (fit != null) fit(xy);
    final a = MillFramePreview.assemble(BenchMill(false, false), frame, xy);
    if (fixtureEnvelope) {
      a.group("Workholding");
      a.addComponent("fixture-envelope",
        MillPanel(200, 150, l.fixtureHeight),
        F.translation(0, l.spindleY, l.tableTop));
      a.addMemberConnector("xyStage/table", "fixtureSeat", F.translation(0, 0, l.tableThickness));
      a.addMemberConnector("fixture-envelope", "seat", F.identity());
      a.addMate("fixture-on-table", "fixed", "xyStage/table", "fixtureSeat", "fixture-envelope", "seat");
    }
    return a;
  }

  static function scene(a:MachineAssembly):std.bytes.Bytes return MillProject.scene(a,
    "mill-large",
    [
      "400 x 300 x 380 mm layout; Shared ribbed saddle and T-slot table; XY drives are not fitted.",
      "Shared full Z and spindle assemblies, including pneumatic release. Motor/screw sizing and structural performance remain provisional."
    ]);
  public static function preview():std.bytes.Bytes return scene(build(MillCapacityLayout()));

  /** The fixture-envelope study: one box on the table, which the tool may enter. */
  public static function envelopeWork():CapacityWork return {
    carried: id -> id == "fixture-envelope",
    tooling: ["tool"]
  };

  static function zMoving(id:String):Bool return id.startsWith("spindle/")
    || (id.startsWith("zAxis/") && MillZAxis.isTranslating(id.removePrefix("zAxis/")));
  /** Members the saddle carries: its mate subtree from the first Y block (set by `verify`). */
  static var yCarried:Map<String, Bool> = [];
  static function xyMoving(id:String, work:CapacityWork):Bool return work.carried(id) || yCarried.exists(id);
  /** Members the X table carries: its mate subtree from the first X block (set by `verify`). */
  static var xCarried:Map<String, Bool> = [];
  static function xMoving(id:String, work:CapacityWork):Bool return work.carried(id) || xCarried.exists(id);

  static function sweep(b:PartBox, id:String, l:MillCapacityLayout, work:CapacityWork):PartBox {
    final dx = xMoving(id, work) ? l.xTravel / 2 + l.overtravel : 0.0;
    final dy = xyMoving(id, work) ? l.yTravel / 2 + l.overtravel : 0.0;
    final dz = zMoving(id) ? l.zTravel + l.toolChangeHeight + l.overtravel : 0.0;
    return PartBox(b.minX - dx, b.minY - dy, b.minZ - (zMoving(id) ? l.overtravel : 0),
      b.maxX + dx, b.maxY + dy, b.maxZ + dz);
  }
  static function extent(b:PartBox):String return '[${b.minX},${b.maxX}]x[${b.minY},${b.maxY}]x[${b.minZ},${b.maxZ}]';
  static function boxPart(b:PartBox):Part
    return materia.machine.component.PartRecordings.evaluate(doc -> doc.boxBetween(b.minX, b.maxX, b.minY, b.maxY,
      b.minZ,
      b.maxZ));

  // The undrilled measured profile: a superset of the running rail at every
  // carriage station, including every drilled section.
  static function runningSection():Part return LinearRail.measuredSection("HGR25R", 300);

  static function drawing(l:MillCapacityLayout):String {
    final s = 0.34;
    final topX = 270.0;
    final topY = 240.0;
    final sideX = 610.0;
    final sideY = 710.0;
    final svg = [
      '<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="840" viewBox="0 0 1200 840">',
      '<style>text{font:15px sans-serif;fill:#172b3a}.title{font-size:23px;font-weight:bold}.note{font-size:13px}.base{fill:#c5cbd0;stroke:#394653}.column{fill:#85929d;stroke:#394653}.moving{fill:#b9d7e8;stroke:#23668d}.head{fill:#a8c5b1;stroke:#396e47}.sweep{fill:none;stroke:#d47b16;stroke-dasharray:6 4}.axis{stroke:#bb3939;stroke-dasharray:3 3}</style>',
      '<rect width="1200" height="840" fill="white"/>',
      '<text class="title" x="30" y="35">Mill capacity study: 400 x 300 x 380 mm</text>',
      '<text x="30" y="61">Packaging only; drive integration, loads, stiffness and vibration remain open.</text>'
    ];
    function label(x:Float, y:Float, t:String):Void svg.push('<text x="' + x + '" y="' + y + '">' + t + '</text>');
    function rect(x:Float, y:Float, w:Float, h:Float, c:String):Void svg.push('<rect class="'
      + c + '" x="' + x + '" y="' + y + '" width="' + w + '" height="' + h + '"/>');
    // Top view: front is at the bottom. Machine X runs left/right.
    function top(x:Float, y:Float, w:Float, d:Float, c:String):Void rect(topX + (x - w / 2) * s,
      topY - (y + d / 2) * s,
      w * s,
      d * s,
      c);
    top(0, l.frame.baseCentreY, l.frame.baseWidth, l.frame.baseDepth, "base");
    top(0, l.frame.columnCentreY, l.frame.columnWidth, l.frame.columnDepth, "column");
    top(0, l.spindleY, l.saddleWidth, l.saddleDepth, "head");
    top(0, l.spindleY, l.tableWidth + l.xTravel, l.tableDepth + l.yTravel, "sweep");
    top(0, l.spindleY, l.tableWidth, l.tableDepth, "moving");
    svg.push('<circle cx="' + topX + '" cy="' + (topY - l.spindleY * s) + '" r="4" fill="#bb3939"/>');
    label(35, 78, "TOP / table at mid travel");
    label(35, 570, 'Base: ' + l.frame.baseWidth + ' x ' + l.frame.baseDepth + ' mm');
    label(35, 595, 'Table: ' + l.tableWidth + ' x ' + l.tableDepth + ' mm');
    label(35, 620, 'Dashed: complete table travel envelope');
    label(35, 645, 'Spindle reach from column face: ' + l.spindleReach + ' mm');
    label(35, 670, 'Table-edge margins: X 150 / Y 50 mm');
    // Side view: horizontal coordinate is machine Y; Z is vertical.
    function side(y:Float, z:Float, d:Float, h:Float, c:String):Void rect(sideX + (y - l.frame.front) * s,
      sideY - (z + h) * s,
      d * s,
      h * s,
      c);
    side(l.frame.front, 0, l.frame.baseDepth, l.frame.baseHeight, "base");
    side(l.frame.columnFront + 4, l.frame.railPlane, l.frame.columnDepth, l.frame.columnHeight, "column");
    side(l.spindleY - l.saddleDepth / 2, l.saddleBottom, l.saddleDepth, l.saddleHeight, "head");
    for (sign in [-1, 1]) {
      side(l.spindleY + sign * l.xRailSpacing / 2 - 30, l.xRailPlane, 60, 40, "column");
      side(l.spindleY + sign * l.xRailSpacing / 2 - 30, l.xRailPlane + 40, 60, l.riserHeight, "moving");
    }
    side(l.spindleY - l.tableDepth / 2, l.tableBottom, l.tableDepth, l.tableThickness, "moving");
    side(l.spindleY - 75, l.tableTop, 150, l.fixtureHeight, "moving");
    side(-22, l.frame.railPlane + l.frame.zRailStart, 22, l.frame.zRailLength, "moving");
    side(l.headRearY, l.carriageCentreZ - l.carriageHeight / 2, l.carriageThickness, l.carriageHeight, "head");
    side(l.headRearY - l.headDepth, l.headBottom, l.headDepth, l.headHeight, "head");
    side(l.headRearY - l.headDepth, l.headBottom, l.headDepth, l.headHeight + l.zTravel, "sweep");
    final axisX = sideX + (l.spindleY - l.frame.front) * s;
    svg.push('<line class="axis" x1="' + axisX + '" x2="'
      + axisX + '" y1="' + (sideY - l.tableTop * s) + '" y2="' + (sideY - (l.gaugeZ + l.zTravel + 300) * s) + '"/>');
    label(610, 95, "SIDE / head at lower stop");
    label(610, 750, 'Table top: ' + l.tableTop + ' mm above casting bottom');
    label(610, 775, 'Gauge to table: ' + l.noseMin + ' to ' + l.noseMax + ' mm');
    label(610,
      800,
      'Column: ' + l.frame.columnWidth + ' x ' + l.frame.columnDepth + ' x ' + l.frame.columnHeight + ' mm');
    label(35,
      760,
      "HG25 rails: X " + l.xRailLength + " / Y " + l.frame.yRailLength + " / Z " + l.frame.zRailLength + " mm");
    label(35, 785, "5 mm overtravel included in clearance checks.");
    label(35, 810, "150 kg payload is a design target; not a verified capacity.");
    svg.push('</svg>');
    return svg.join("\n");
  }

  /** Poses, guide margins, continuous swept envelopes, service access, persistence and spindle payload for any
   * capacity-derived mill with `work` on its table. Returns the number of swept envelope pairs audited.
   */
  public static function verify(l:MillCapacityLayout,
      a:MachineAssembly,
      work:CapacityWork,
      ?registry:ComponentRegistry):Int {
    final zLayout = l.zLayout();
    final zAxis = MillZAxis(zLayout);
    final zFrame = BenchMillFrame.create(l.frame, zLayout);
    final parents = a.mateParents();
    xCarried = [];
    yCarried = [];
    for (row in a.components()) {
      var id:Null<String> = row.id;
      final seen:Map<String, Bool> = [];
      while (id != null && !seen.exists(id)) {
        if (id == "xyStage/blockX0") xCarried.set(row.id, true);
        if (id == "xyStage/blockY0") {
          yCarried.set(row.id, true);
          break;
        }
        seen.set(id, true);
        id = parents.get(id);
      }
    }
    MillZAxisIntegrity.check(zAxis, zFrame, l.overtravel).throwIfErrors();
    check(true, "Shared Z assembly clears frame and stationary hardware through overtravel");
    final model = AssemblyModel("mm");
    a.addTo(model, "");
    final state = AssemblyState(model.definition("capacity"));
    // Z zero is the top stop: the tool-change position when one is reserved.
    final stroke = l.zTravel + l.toolChangeHeight;
    for (x in [-l.xTravel / 2, 0, l.xTravel / 2]) {
      for (y in [-l.yTravel / 2, 0, l.yTravel / 2]) {
        for (z in [
          -stroke,
          -stroke / 2,
          0.0
        ]) {
          state.setJoint("xyStage/x", x);
          state.setJoint("xyStage/y", y);
          state.setJoint("zAxis/z", z);
          state.forwardKinematics();
          final table = state.worldPose("xyStage/table");
          final saddle = state.worldPose("xyStage/saddle");
          final head = state.worldPose("zAxis/head");
          final spindle = state.worldPose("spindle/spindle");
          near(table.x, -x, "table X");
          near(table.y, l.spindleY - y, "table Y");
          near(saddle.x, 0, "saddle independent of X");
          near(head.z, l.headBottom + stroke + z, "head Z");
          near(spindle.z, l.gaugeZ + stroke + z, "spindle gauge Z");
          check(l.tableWidth / 2 - Math.abs(x) >= 150, "X table edge coverage");
          check(l.tableDepth / 2 - Math.abs(y) >= 50, "Y table edge coverage");
          check(spindle.z - l.tableTop >= l.noseMin - 1e-6,
            "minimum gauge-to-table distance: " + (spindle.z - l.tableTop));
          final motorPose:AssemblyFrame = state.worldPose("zAxis/motor");
          final nutPose:AssemblyFrame = state.worldPose("zAxis/nut");
          near(motorPose.z, zLayout.motorFace, "Z motor remains fixed");
          near(nutPose.z, zLayout.headCentre + zLayout.nut.bodyLength / 2 + z, "Z nut follows carriage");
          near(state.joint("zAxis/screw-turn"), zLayout.nut.rotationFor(-z), "Z screw follows signed lead");
        }
      }
    }
    state.setJoint("spindle/drawbar-release", 0);
    state.setJoint("spindle/pistonRod-release", 0);
    state.forwardKinematics();
    final clampedBar:AssemblyFrame = state.worldPose("spindle/drawbar");
    final retractedRod:AssemblyFrame = state.worldPose("spindle/pistonRod");
    state.setJoint("spindle/drawbar-release", 4.5);
    state.setJoint("spindle/pistonRod-release", MillDrawbarLayout.RELEASE_STROKE);
    state.forwardKinematics();
    final releasedBar:AssemblyFrame = state.worldPose("spindle/drawbar");
    final extendedRod:AssemblyFrame = state.worldPose("spindle/pistonRod");
    near(releasedBar.z - clampedBar.z, -4.5, "Shared drawbar inspection stroke");
    near(extendedRod.z - retractedRod.z,
      -MillDrawbarLayout.RELEASE_STROKE,
      "Shared pneumatic release inspection stroke");
    state.setJoint("spindle/drawbar-release", 0);
    state.setJoint("spindle/pistonRod-release", 0);
    state.forwardKinematics();
    // True continuous running-section check. Bounding boxes would fill the ball tracks.
    final block = LinearRailBlock.metric("HGH25CA", LinearRailBlock.SUPPLIER).geometry();
    final rail = runningSection();
    final uniform = rail.translated(Vector(0, 0, -150));
    rail.close();
    var common = block.intersect(uniform);
    check(common.volume() < 1e-5, "HG25 block clears its running section");
    common.close();
    final misplaced = block.translated(Vector(0, -2, 0));
    common = misplaced.intersect(uniform);
    check(common.volume() > 1, "guide audit detects a 2 mm seating error");
    common.close();
    misplaced.close();
    uniform.close();
    block.close();

    state.setJoint("xyStage/x", 0);
    state.setJoint("xyStage/y", 0);
    state.setJoint("zAxis/z", -stroke);
    state.forwardKinematics();
    final cache = PosedParts();
    final boxes:Map<String, PartBox> = [];
    final rows = a.components();
    for (id in [
      "frame/base/casting",
      "frame/column/casting",
      "zAxis/head",
      "xyStage/saddle",
      "xyStage/table",
      "zAxis/carriage"
    ]) {
      final shape = cache.local(rows.filter(row -> row.id == id)[0].component);
      check(shape.valid() && shape.solidCount() == 1, "Connected valid study solid: " + id);
    }
    for (row in rows) boxes.set(row.id, sweep(cache.box(row.component, state.worldPose(row.id)), row.id, l, work));
    var audited = 0;
    function clear(first:String, second:String):Void {
      if (first.startsWith("spindle/")
        && work.tooling.contains(first.removePrefix("spindle/")) && work.carried(second)) {
        return;
      }
      if (work.exact != null) {
        for (pair in work.exact) {
          if ((pair.moving == first && pair.on == second)
            || (pair.moving == second && pair.on == first)) {
            return;
          }
        }
      }
      final b1 = boxes.get(first);
      final b2 = boxes.get(second);
      if (b1 == null || b2 == null) throw 'Missing swept box for $first or $second';
      audited++;
      if (PosedParts.apart(b1, b2)) return;
      final p = boxPart(b1);
      final q = boxPart(b2);
      final intersection = p.intersect(q);
      final v = intersection.volume();
      intersection.close();
      p.close();
      q.close();
      check(v < 1e-5, 'Continuous swept envelopes collide: $first ${extent(b1)} / $second ${extent(b2)} ($v mm3)');
    }
    for (row in rows) {
      if (xyMoving(row.id, work)
        || row.id.startsWith("spindle/")) {
        for (other in rows) {
          if (!xyMoving(other.id, work) && !zMoving(other.id)) {
            if (row.id.startsWith("xyStage/blockY") && other.id.startsWith("xyStage/railY")) continue;
            if (row.id.startsWith("blockZ") && other.id.startsWith("railZ")) continue;
            clear(row.id, other.id);
          }
        }
      }
    }
    for (row in rows) {
      if (zMoving(row.id)) {
        for (other in rows) {
          if (xyMoving(other.id, work)) clear(row.id, other.id);
        }
      }
    }
    // Guide support includes the overtravel and the full imported axial envelopes.
    final guide = LinearRailSystem.catalog().get("HGH25CA");
    final lo = HgReferenceData.low("HGH25CA");
    final hi = HgReferenceData.high("HGH25CA");
    check(l.xRailLength / 2 - l.xTravel / 2 - l.overtravel - l.xBlockSpan - Math.max(-lo[2], hi[2])
      >= guide.railEndMargin,
      "X guide end margins");
    check(l.spindleY - l.yTravel / 2 - l.overtravel - l.yBlockSpan + lo[2] - l.frame.yRailStart >= guide.railEndMargin,
      "Y front guide end margin");
    check(l.frame.yRailStart + l.frame.yRailLength - (l.spindleY + l.yTravel / 2 + l.overtravel + l.yBlockSpan + hi[2])
      >= guide.railEndMargin,
      "Y rear guide end margin");
    check(l.carriageCentreZ - l.overtravel - l.zBlockSpan + lo[2] - (l.frame.railPlane + l.frame.zRailStart)
      >= guide.railEndMargin,
      "Z lower guide end margin");
    check(l.frame.railPlane + l.frame.zRailStart + l.frame.zRailLength
      - (l.carriageCentreZ + stroke + l.overtravel + l.zBlockSpan + hi[2]) >= guide.railEndMargin,
      "Z upper guide end margin");
    // Straight front approaches to the head flange bolts, with the tool
    // entering the counterbore and no installed receiving bolt in the tool volume.
    final axisPoses:Map<String, AssemblyFrame> = zAxis.solvedPoses();
    final headPose = axisPoses.get("head");
    if (headPose == null) throw "Missing pose for head";
    final headPart = cache.posed(zAxis.head, headPose);
    for (row in zAxis.components()) {
      if (row.id.startsWith("headBolt")) {
        final p = axisPoses.get(row.id);
        if (p == null) throw 'Missing pose for ${row.id}';
        final px = p.x;
        final pz = p.z;
        final tool = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderAlong(Vector(px, 0, pz),
          Vector.Y(), 5.5, zLayout.headBack - zAxis.head.parameterNumber("reach") - 20,
          zLayout.headBack - zAxis.head.parameterNumber("rearPlate") + MillZHead.COUNTERBORE_DEPTH));
        final hit = tool.intersect(headPart);
        check(hit.volume() < 1e-5, "Larger head bolt retains straight tool access");
        hit.close();
        tool.close();
      }
    }
    headPart.close();
    // Motor body can lift vertically out after removal of its mounting screws.
    final motorPose = axisPoses.get("motor");
    if (motorPose == null) throw "Missing pose for motor";
    final motorBox = cache.box(zLayout.motor, motorPose);
    final extraction = PartBox(motorBox.minX, motorBox.minY, motorBox.minZ,
      motorBox.maxX, motorBox.maxY, motorBox.maxZ + 150);
    final extractionPart = boxPart(extraction);
    final zFramePoses = zFrame.solvedPoses();
    for (row in zFrame.components()) {
      final p = zFramePoses.get(row.id);
      if (p == null) throw 'Missing pose for ${row.id}';
      if (PosedParts.apart(extraction, cache.box(row.component, p))) continue;
      final obstacle = cache.posed(row.component, p);
      final hit = extractionPart.intersect(obstacle);
      check(hit.volume() < 1e-5, "Z motor vertical extraction clears " + row.id);
      hit.close();
      obstacle.close();
    }
    extractionPart.close();
    cache.close();
    final restored = MachineAssembly.decode(a.encode(), registry ?? MillingComponents.registry());
    restored.validate();
    check(restored.components().length == a.components().length, "capacity assembly persists");
    MillSpindleIntegrity.checkPayload(a,
      zLayout,
      {
        xHalfTravel: l.xTravel / 2,
        yHalfTravel: l.yTravel / 2,
        member: id -> xyMoving(id, work),
        table: id -> xMoving(id, work),
        fixed: id -> !xyMoving(id, work),
        tooling: work.tooling,
        work: work.carried
      }).throwIfErrors();
    MillSpindleIntegrity.checkMotorRemoval(a, l.spindle.motorRemoval()).throwIfErrors();
    check(true, "Shared full spindle payload and motor removal clearances");
    return audited;
  }

  public static function main():Void {
    final l = MillCapacityLayout();
    final a = build(l);
    a.validate();
    final zLayout = l.zLayout();
    final audited = verify(l, a, envelopeWork());
    final previewBytes = scene(a);
    final decoded = SceneArtifact.decode(previewBytes);
    for (id in ["carriage", "head", "screw", "nut", "motor", "motorMount", "floatingBearing", "coupling"]) {
      check(decoded.parts.count(part -> part.id == "zAxis/" + id) == 1,
        "Preview retains shared Z member: " + id);
    }
    for (id in ["motor", "belt", "drawbar", "pistonRod", "cylinder", "reactionFrame", "holder"]) {
      check(decoded.parts.count(part -> part.id == "spindle/" + id) == 1,
        "Preview retains complete spindle: " + id);
    }
    check(!decoded.parts.any(part -> part.id == "carriage" || part.id == "head"),
      "No duplicate placeholder Z members");
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/capacity";
    std.fs.Files.createDirectory(dir).unwrap();
    final report = {
      status: "packaging study; drives and structural performance not qualified",
      units: "mm",
      travel: {x: l.xTravel, y: l.yTravel, z: l.zTravel},
      table: {width: l.tableWidth, depth: l.tableDepth, top: l.tableTop, payloadTargetKg: l.payloadTargetKg},
      spindle: {
        columnReach: l.spindleReach,
        gaugeToTableMin: l.noseMin,
        gaugeToTableMax: l.noseMax,
        fixtureEnvelopeHeight: l.fixtureHeight
      },
      base: {
        width: l.frame.baseWidth,
        depth: l.frame.baseDepth,
        height: l.frame.baseHeight,
        front: l.frame.front,
        rear: l.frame.rear
      },
      column: {width: l.frame.columnWidth, depth: l.frame.columnDepth, height: l.frame.columnHeight},
      guides: {
        rail: "HGR25R",
        block: "HGH25CA",
        xLength: l.xRailLength,
        yLength: l.frame.yRailLength,
        zLength: l.frame.zRailLength,
        xSpacing: l.xRailSpacing,
        ySpacing: l.frame.yRailSpacing,
        zSpacing: l.frame.zRailSpacing
      },
      zAxis: {
        motor: zLayout.motor.designation,
        screwLength: zLayout.screw.totalLength,
        screwDiameter: zLayout.screw.thread.screwDiameter,
        lead: zLayout.screw.thread.signedLead(),
        driveSizing: "reference only; not sized for larger machine"
      },
      checks: {
        assertions: assertions,
        continuousEnvelopePairs: audited,
        overtravel: l.overtravel,
        poses: 27,
        service: ["straight head bolt access", "150 mm vertical motor-body extraction after unbolting"]
      },
      pending: [
        "Saddle/table detail and XY drive integration; Z drive sizing remains provisional",
        "Screw diameter, lead, supports and critical-speed checks",
        "Leadshine motor sizing from moving masses and duty",
        "Spindle drive/release qualification, ATC and enclosure packaging",
        "Structural tool-to-workpiece compliance and modes",
        "Finished mass, payload reactions, support stiffness and feet selection"
      ]
    };
    std.fs.Files.writeText(dir + "/dimensions.svg", drawing(l)).unwrap();
    std.fs.Files.writeText(dir + "/checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    std.fs.Files.writeText(dir + "/mill-capacity.assembly.json", a.encode()).unwrap();
    std.fs.Files.write(dir + "/mill-capacity.mtrg", previewBytes).unwrap();
    println('Mill capacity: $assertions assertions; $audited continuous envelope pairs passed');
  }
}
