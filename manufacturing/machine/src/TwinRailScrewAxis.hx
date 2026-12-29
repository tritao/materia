package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.MotorMount;
import materia.machine.motion.ShaftCoupling;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.RetainingRing;
import materia.machine.standard.SocketHeadCapScrew;

typedef AxisClearance = {
  var travel:Float;
  var a:String;
  var b:String;
  var intersectionMm3:Float;
}

typedef AxisHardware = {
  var id:String;
  var size:String;
  var length:Float;
  var grip:Float;
  var engagement:Float;
  var availableDepth:Float;
  var interfacePair:String;
  var minimumEngagement:Float;
}

private typedef AxisBoltSpec = {
  var size:String;
  var length:Float;
  var grip:Float;
  var depth:Float;
  var pair:String;
}

/** Reusable purchased-support twin-rail axis for the checked RBK12/SFU16/HGR15 interface.
 * Component selection and fabrication layout are explicit inputs; supplier selection stays in the separate sourcing layer.
 * Unlike the generic LinearAxis rod/rail envelope, this template includes the actual support stack
 * and installation hardware. The supplier CAD's 0.5 mm stack discrepancy is retained.
 */
class TwinRailScrewAxis extends MachineAssembly {
  public final screw:LeadScrew;
  public final nut:LeadScrewNut;
  public final mount:MotorMount;
  public final hardware:Array<AxisHardware> = [];
  public function new(public final layout:ScrewAxisLayout,
      public final selected:ScrewAxisComponents,
      ?fabricate:(String) -> MachineComponent,
      ?coupling:ShaftCoupling) {
    super();
    selected.check(layout);
    mount = selected.mount;
    screw = selected.screw;
    nut = selected.nut;
    if (fabricate == null) fabricate = kind -> ScrewAxisPart(kind, "v2-tapped", layout);
    if (coupling == null) coupling = ScrewAxisCoupling(selected.motor.variant.shaftLength);
    if (Math.abs(coupling.boreA - selected.motor.variant.shaftDiameter) > 1e-6 || Math.abs(coupling.boreB - 10) > 1e-6
      || Math.abs(coupling.connector("motorEnd").frame.z - (selected.motor.variant.shaftLength - 12)) > 1e-6
      || Math.abs(coupling.connector("screwEnd").frame.z - 28.5) > 1e-6 || coupling.length != 40
      || coupling.outerDiameter != 25) {
      throw "Incompatible axis coupling bores or engagement connectors";
    }
    addComponent("base", fabricate("base"));
    addComponent("rbk", mount);
    addMate("rbk-base", "fixed", "base", "rbk", "rbk", "base");
    addComponent("motor", selected.motor);
    addMate("motor-mount", "fixed", "rbk", "motor", "motor", "mountFace");
    addComponent("screw", screw);
    addMate("screwTurn", "continuous", "base", "screwSeat", "screw", "raceStart");
    addComponent("coupling", coupling);
    addMate("coupling-screw", "fixed", "screw", "input", "coupling", "screwEnd");
    addConstraint("motor-coupling-axis", "continuous", "motor", "shaftTip", "coupling", "motorEnd");
    addComponent("bf12", selected.support);
    addMate("bf12-base", "fixed", "base", "floating", "bf12", "base");
    addComponent("outputRing", RetainingRing.forShaft(10));
    addMate("ring-groove", "fixed", "screw", "outputRing", "outputRing", "seat");
    for (side in ["Left", "Right"]) {
      addComponent("riser" + side, fabricate("riser" + side));
      addMate("riser-base-" + side, "fixed", "base", "riser" + side, "riser" + side, "base");
      addComponent("rail" + side, selected.rail);
      addMate("rail-riser-" + side, "fixed", "riser" + side, "rail", "rail" + side, "base");
    }
    addComponent("bracket", fabricate("nutBracket"));
    addMateOnAxis("travel",
      "prismatic",
      "base",
      "travel",
      "bracket",
      "slide",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {lower: 0, upper: layout.travel, velocity: null, effort: null}
      });
    addComponent("carriage", fabricate("carriage"));
    addMate("plate-bracket", "fixed", "bracket", "plate", "carriage", "base");
    addComponent("ballNut", nut);
    addMate("nut-bracket", "fixed", "bracket", "nut", "ballNut", "mountFace");
    for (side in ["Left", "Right"]) {
      addComponent("block" + side, selected.block);
      addMate("block-carriage-" + side, "fixed", "carriage", "guide" + side, "block" + side, "top");
      addConstraint("block-rail-" + side, "prismatic", "rail" + side, "axis", "block" + side, "rail");
    }
    // Kinematics only: the RBK's deep-groove bearing axial stiffness/preload is
    // not specified. Do not substitute the generic preloaded BK support law.
    addCoupling("lead", "travel", "screwTurn", 2 * Math.PI / nut.thread.signedLead());
    // All fasteners have installed geometry and independent BOM entries. Threaded-host
    // penetration is intentional; no preload or load rating is inferred.
    final baseHoles = mount.spec.baseHoles;
    for (i in 0...baseHoles.length) {
      final h = baseHoles[i];
      final recess:Float = h.counterboreDepth ?? 0;
      final top = h.topY;
      if (top == null) throw "Mount base hole has no measured seat height";
      final grip:Float = top - recess;
      tappedBolt("rbkBolt" + i,
        "base",
        F.alongY(h.x, grip, h.z, 0, 1, 0),
        {size: "M6", length: h.z == 40 ? 40 : 45, grip: grip, depth: 12, pair: "rbk/base"},
        h.z == 40);
    }
    for (i in 0...2) {
      tappedBolt("bfBolt" + i,
        "base",
        F.alongY(i == 0 ? -23 : 23, 31, layout.floatingZ(), 0, 1, 0),
        {size: "M6", length: 40, grip: 31, depth: 12, pair: "bf12/base"});
    }
    for (side in [-1, 1]) {
      for (z in layout.riserBolts()) {
        tappedBolt('riser-$side-$z',
          "base",
          F.alongY(side * (layout.halfSpacing() + ScrewAxisPart.RISER_BOLT_OFFSET),
          ScrewAxisPart.riserBoltSeat(),
          z,
          0,
          1,
          0),
          {size: "M6", length: 40, grip: ScrewAxisPart.riserBoltSeat(), depth: 12, pair: "riser/base"});
      }
    }
    for (side in ["Left", "Right"]) {
      for (z in selected.rail.holePositions) {
        final x = side == "Left" ? -layout.halfSpacing() : layout.halfSpacing();
        bolt('rail-$side-$z',
          "base",
          F.alongY(x, 46.7, z + 100, 0, 1, 0),
          {size: "M4", length: 20, grip: 9.7, depth: 12, pair: "rail/riser"},
          6);
      }
    }
    for (p in selected.motor.boltPattern()) {
      final id = 'motor-${hardware.length}';
      final grip = selected.motor.variant.mountHoleDepth + (selected.motorWasher ? 0.8 : 0);
      bolt(id,
        "base",
        F.alongY(p.x, 25 + p.y, -grip, 0, 0, -1),
        {size: "M4", length: 12, grip: grip, depth: 12, pair: "motor/rbk"});
      if (selected.motorWasher) {
        attach(id + "-washer",
          FlatWasher.metric("M4"),
          "base",
          F.alongY(p.x, 25 + p.y, -grip, 0, 0, 1));
      }
    }
    final points = nut.boltPattern();
    for (i in 0...points.length) {
      final p = points[i];
      tappedBolt("nutBolt" + i,
        "bracket",
        F.alongY(p.x, 25 + p.y, 0, 0, 0, -1),
        {size: "M5", length: 20, grip: 10, depth: 10, pair: "nut/bracket"},
        true);
    }
    for (x in [-30.0, 30]) {
      for (z in [-10.0, 10]) {
        tappedBolt('foot-$x-$z',
          "carriage",
          F.alongY(x, 10, z, 0, 1, 0),
          {size: "M6", length: 20, grip: 10, depth: 10, pair: "carriage/bracket"});
      }
    }
    for (side in [-layout.halfSpacing(), layout.halfSpacing()]) {
      for (x in [-13.0, 13]) {
        for (z in [-13.0, 13]) {
          bolt('block-$side-$x-$z',
            "carriage",
            F.alongY(side + x, 7.5, z, 0, 1, 0),
            {size: "M4", length: 12, grip: 7.5, depth: selected.blockThreadDepth, pair: "carriage/block"},
            4);
        }
      }
    }
    bolt("clampA",
      "coupling",
      F.alongY(0, 12.5, 6, 0, 1, 0),
      {size: "M4", length: 10, grip: 9.825, depth: 10, pair: "coupling/motor shaft contact"});
    bolt("clampB",
      "coupling",
      F.alongY(0, 12.5, 34, 0, 1, 0),
      {size: "M4", length: 8, grip: 7.5, depth: 8, pair: "coupling/screw shaft contact"});
    for (h in hardware) {
      if (!h.interfacePair.startsWith("coupling/") && (h.engagement < h.minimumEngagement
        || h.engagement > h.availableDepth)) {
        throw "Incompatible axis screw engagement: " + h.id;
      }
    }
  }
  function attach(id:String, part:MachineComponent, parent:String, pose:AssemblyFrame):Void {
    addComponent(id, part);
    addMemberConnector(parent, id + "-seat", pose);
    addMemberConnector(id, "installation", F.axial(0, 0, 0));
    addMate(id + "-fixed", "fixed", parent, id + "-seat", id, "installation");
  }
  function bolt(id:String, parent:String, seat:AssemblyFrame, spec:AxisBoltSpec, minimum:Float = 0):Void {
    final part = SocketHeadCapScrew.metric(spec.size, spec.length);
    attach(id, part, parent, seat);
    hardware.push({
      id: id,
      size: spec.size,
      length: spec.length,
      grip: spec.grip,
      engagement: spec.length - spec.grip,
      availableDepth: spec.depth,
      interfacePair: spec.pair,
      minimumEngagement: minimum == 0 ? 1.3 * part.diameter : minimum
    });
  }
  /** Threads live in the fabricated receiving part; the purchased part keeps its clearance holes. */
  function tappedBolt(id:String, parent:String, seat:AssemblyFrame, spec:AxisBoltSpec, washer:Bool = false):Void {
    var headSeat = seat;
    var stack = spec.grip;
    if (washer) {
      final flat = FlatWasher.metric(spec.size);
      attach(id + "-washer", flat, parent, seat);
      stack += flat.thickness;
      headSeat = F.compose(seat, F.translation(0, flat.thickness, 0));
    }
    bolt(id,
      parent,
      headSeat,
      {size: spec.size, length: spec.length, grip: stack, depth: spec.depth, pair: spec.pair},
      1.5 * SocketHeadCapScrew.metric(spec.size, spec.length).diameter);
  }
  /** Nominal solid intersections at start, midpoint and end. Thread penetration is intentional;
   * only installation pairs which must clear are tested. This is not a load/preload qualification.
   */
  public function installationClearances():Array<AxisClearance> {
    final state = AssemblyState(definition());
    final cache = PosedParts();
    final entries:Map<String, MachineComponent> = [];
    for (entry in components()) entries.set(entry.id, entry.component);
    final pairs = [
      ["rbk", "screw"],
      ["rbk", "coupling"],
      ["rbk", "base"],
      ["bf12", "screw"],
      ["bf12", "base"],
      ["coupling", "motor"],
      ["coupling", "screw"],
      ["ballNut", "screw"],
      ["ballNut", "bracket"],
      ["bracket", "base"],
      ["bracket", "riserLeft"],
      ["bracket", "riserRight"],
      ["carriage", "rbk"],
      ["carriage", "bf12"],
      ["blockLeft", "railLeft"],
      ["blockRight", "railRight"],
      ["blockLeft", "riserLeft"],
      ["blockRight", "riserRight"],
      ["blockLeft", "carriage"],
      ["blockRight", "carriage"],
      ["blockLeft", "bracket"],
      ["blockRight", "bracket"]
    ];
    for (h in hardware) {
      if (h.interfacePair == "motor/rbk") {
        pairs.push(["motor", h.id]);
        if (entries.exists(h.id + "-washer")) pairs.push(["motor", h.id + "-washer"]);
      }
      if (h.interfacePair == "riser/base") {
        for (side in ["Left", "Right"]) pairs.push(["block" + side, h.id]);
      }
      if (h.interfacePair == "carriage/block") pairs.push(["carriage", h.id]);
      if (h.interfacePair == "nut/bracket") pairs.push(["ballNut", h.id]);
      if (h.interfacePair == "rbk/base") pairs.push(["rbk", h.id]);
      if (h.interfacePair == "bf12/base") pairs.push(["bf12", h.id]);
    }
    final result:Array<AxisClearance> = [];
    defer cache.close();
    for (travel in [0.0, layout.travel / 2, layout.travel]) {
      setTravel(state, travel);
      final poses = solvedPoses(state);
      for (pair in pairs) {
        final a = entries.get(pair[0]);
        final poseA = poses.get(pair[0]);
        final b = entries.get(pair[1]);
        final poseB = poses.get(pair[1]);
        if (a == null || poseA == null || b == null || poseB == null)
          throw 'Missing clearance entry for ${pair[0]}/${pair[1]}';
        result.push({
          travel: travel,
          a: pair[0],
          b: pair[1],
          intersectionMm3: cache.overlap(a, poseA, b, poseB)
        });
      }
    }
    return result;
  }
  public function validateInstallation():Void {
    validate();
    for (row in installationClearances()) {
      if (row.intersectionMm3 > 0.001) {
        throw "Axis installation clash "
          + row.a + "/" + row.b + " at " + row.travel + " mm: " + row.intersectionMm3 + " mm3";
      }
    }
  }
  public function setTravel(state:AssemblyState, value:Float):Void {
    if (!Math.isFinite(value) || value < 0 || value > layout.travel) throw "Travel outside configured axis limits";
    state.setJoint("travel", value);
  }
}
