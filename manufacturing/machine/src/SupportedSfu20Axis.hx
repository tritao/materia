package materia.machine.assembly;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.component.MachineComponent;
import materia.machine.motion.DsgNutHousing;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.SfuDrawingScrew;
import materia.machine.motion.SfuNut;
import materia.machine.motion.ShaftCoupling;
import materia.machine.standard.FinePitchNut;
import materia.machine.standard.RetainingRing;
import materia.machine.standard.SocketHeadCapScrew;

private typedef Sfu20BoltSpec = {
  var size:String;
  var length:Float;
  var host:String;
  var grip:Float;
  var depth:Float;
}

/** Complete fixed/floating SFU20 axis. Purchased parts use their catalogue geometry;
 * only base, rail risers, carriage and motor bracket are fabricated.
 * DSG depths (12/10 mm), 16 mm race root and 6 mm retaining-nut height are explicit reference assumptions.
 */
class SupportedSfu20Axis extends MachineAssembly {
  public final layout:Sfu20AxisLayout;
  public final screw:SfuDrawingScrew;
  public final nut:SfuNut;
  public final housing:DsgNutHousing;
  public final fixed:ScrewSupportUnit;
  public final floating:ScrewSupportUnit;
  public final rail:LinearRail;
  public final block:LinearRailBlock;
  public final hardware:Array<{id:String, host:String, grip:Float, engagement:Float, depth:Float}> = [];
  public final threadedPairs:Array<String> = [];
  public function new(?layout:Sfu20AxisLayout) {
    super();
    if (layout == null) layout = Sfu20AxisLayout();
    this.layout = layout;
    final l = layout;
    screw = SfuDrawingScrew("SFU2005", l.screwLength, 16);
    nut = SfuNut("SFU2005", 16);
    housing = DsgNutHousing("DSG20H", 12, 10);
    fixed = ScrewSupportUnit.model("BK15", "vallder");
    floating = ScrewSupportUnit.model("BF15", "vallder");
    rail = LinearRail.metric("HGH20CA", l.railLength, LinearRail.MEASURED);
    block = LinearRailBlock.metric("HGH20CA", LinearRailBlock.SUPPLIER);
    addComponent("base", Sfu20AxisPart("base", l));
    attach("fixed", fixed, "base", AssemblyFrame(0, 28, l.fixedCentreZ(), 0, 1, 0, 0));
    attach("floating", floating, "base", F.translation(0, 28, l.floatingCentreZ()));
    attach("motorBracket", Sfu20AxisPart("motorBracket", l), "base", F.identity());
    attach("motor", NemaStepper.model("23HS22-2804S"), "base", F.translation(0, 28, 0));
    addComponent("screw", screw);
    addMemberConnector("base", "screwSeat", F.axial(0, 28, 40));
    addMemberConnector("screw", "installation", F.axial(0, 0, 0));
    addMate("screwTurn", "continuous", "base", "screwSeat", "screw", "installation");
    attach("coupling",
      ShaftCoupling(6.35, 12, 25, 40, [{z: 6.0, angle: Math.PI / 2}, {z: 34.0, angle: Math.PI / 2}]),
      "screw",
      F.translation(0, 0, -31));
    attach("retainingNut", FinePitchNut(), "screw", F.translation(0, 0, 20));
    attach("outputRing", RetainingRing.forShaft(15), "screw", F.translation(0, 0, screw.grooveStart + 0.075));
    for (side in ["Left", "Right"]) {
      final x = side == "Left" ? -l.railSpacing / 2 : l.railSpacing / 2;
      attach("riser" + side, Sfu20AxisPart("riser" + side, l), "base", F.translation(x, 0, 140));
      attach("rail" + side, rail, "base", F.translation(x, 37.5, 140));
    }
    addComponent("carriage", Sfu20AxisPart("carriage", l));
    addMemberConnector("base", "travelSeat", F.axial(0, 50, 200));
    addMemberConnector("carriage", "slide", F.axial(0, 0, 0));
    addMateOnAxis("travel",
      "prismatic",
      "base",
      "travelSeat",
      "carriage",
      "slide",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {lower: 0, upper: l.travel, velocity: null, effort: null}
      });
    attach("housing", housing, "carriage", AssemblyFrame(0, 0, -20, 0, 0, 1, 0));
    attach("nut", nut, "carriage", AssemblyFrame(0, -22, -40, 0, 0, -Math.sqrt(0.5), Math.sqrt(0.5)));
    for (side in ["Left", "Right"]) {
      final x = side == "Left" ? -l.railSpacing / 2 : l.railSpacing / 2;
      attach("block" + side, block, "carriage", F.translation(x, -12.5, 0));
      addConstraint("guide" + side, "prismatic", "rail" + side, "axis", "block" + side, "rail");
    }
    addCoupling("lead", "travel", "screwTurn", 2 * Math.PI / screw.thread.signedLead());
    for (z in [-7.5, 7.5]) {
      for (x in [-27.0, 27]) {
        bolt('bk-$x-$z',
          "base",
          F.alongY(x, 31.5, l.fixedCentreZ() + z, 0, 1, 0),
          {size: "M6", length: 45, host: "base", grip: 31.5, depth: 14});
      }
    }
    for (x in [-27.0, 27]) {
      bolt('bf-$x',
        "base",
        F.alongY(x, 31.5, l.floatingCentreZ(), 0, 1, 0),
        {size: "M6", length: 45, host: "base", grip: 31.5, depth: 14});
    }
    for (x in [-38.0, 38]) {
      bolt('motorFoot-$x',
        "base",
        F.alongY(x, 8, 30, 0, 1, 0),
        {size: "M6", length: 20, host: "base", grip: 8, depth: 14});
    }
    for (side in [-1, 1]) {
      for (z in [150.0, 140 + l.railLength - 10]) {
        bolt('riser-$side-$z',
          "base",
          F.alongY(side * (l.railSpacing / 2 + 16), 13.5, z, 0, 1, 0),
          {size: "M6", length: 25, host: "base", grip: 13.5, depth: 14});
      }
    }
    for (side in ["Left", "Right"]) {
      final x = side == "Left" ? -l.railSpacing / 2 : l.railSpacing / 2;
      for (z in rail.holePositions) {
        bolt('rail-$side-$z',
          "base",
          F.alongY(x, 29, 140 + z, 0, 1, 0),
          {size: "M5", length: 20, host: "riser" + side, grip: 9, depth: 12});
      }
      for (dx in [-16.0, 16]) {
        for (z in [-18.0, 18]) {
          bolt('block-$side-$dx-$z',
            "carriage",
            F.alongY(x + dx, 6, z, 0, 1, 0),
            {size: "M5", length: 12, host: "block" + side, grip: 6, depth: 6});
        }
      }
    }
    for (x in [-24.0, 24]) {
      for (z in [-12.0, 12]) {
        bolt('housing-$x-$z',
          "carriage",
          F.alongY(x, 14, z, 0, 1, 0),
          {size: "M6", length: 25, host: "housing", grip: 14, depth: 12});
      }
    }
    for (p in housing.flangePattern()) {
      bolt('nut-${hardware.length}',
        "carriage",
        F.alongY(-p.x, -22 - p.y, -30, 0, 0, -1),
        {size: "M6", length: 20, host: "housing", grip: 10, depth: 10});
    }
    for (x in [-23.57, 23.57]) {
      for (y in [-23.57, 23.57]) {
        bolt('motor-$x-$y',
          "base",
          F.alongY(x, 28 + y, -5, 0, 0, -1),
          {size: "M4", length: 10, host: "motorBracket", grip: 5, depth: 6});
      }
    }
    // Radial screws deliberately contact shaft envelopes; only their shaft-contact pairs are exempted.
    attach("clampMotor", SocketHeadCapScrew.metric("M4", 10), "coupling", fastenerPose(F.alongY(0, 12.5, 6, 0, 1, 0)));
    attach("clampScrew", SocketHeadCapScrew.metric("M4", 8), "coupling", fastenerPose(F.alongY(0, 12.5, 34, 0, 1, 0)));
    threadedPairs.push(pair("clampMotor", "coupling"));
    threadedPairs.push(pair("clampScrew", "coupling"));
    threadedPairs.push(pair("clampMotor", "motor"));
    threadedPairs.push(pair("clampScrew", "screw"));
  }
  // Connector joint axes are +Y; fastener CAD axes are +Z.
  static function fastenerPose(seat:AssemblyFrame):AssemblyFrame return F.compose(seat,
    F.inverse(F.axial(0, 0, 0)));
  static function pair(a:String, b:String):String return std.Comparison.compare(a, b) < 0 ? a + "/" + b : b + "/" + a;
  function attach(id:String, component:MachineComponent, parent:String, pose:AssemblyFrame):Void {
    addComponent(id, component);
    addMemberConnector(parent, id + "Seat", pose);
    addMemberConnector(id, "installation", F.identity());
    addMate(id + "Fixed", "fixed", parent, id + "Seat", id, "installation");
  }
  function bolt(id:String, parent:String, seat:AssemblyFrame, spec:Sfu20BoltSpec):Void {
    final p = SocketHeadCapScrew.metric(spec.size, spec.length);
    final engagement = spec.length - spec.grip;
    if (engagement < p.diameter || engagement > spec.depth + 1e-9) throw "Invalid SFU20 hardware engagement: " + id;
    attach(id, p, parent, fastenerPose(seat));
    hardware.push({id: id, host: spec.host, grip: spec.grip, engagement: engagement, depth: spec.depth});
    threadedPairs.push(pair(id, spec.host));
  }
  public function setTravel(state:AssemblyState, value:Float):Void {
    if (!Math.isFinite(value) || value < 0 || value > layout.travel) throw "Travel outside SFU20 axis limits";
    state.setJoint("travel", value);
  }
  /** Every component pair, including hardware, except explicitly listed threaded/contact pairs.
   * Samples include eight shaft phases to expose rotating clamp-head clearance.
   */
  public function installationClearances():Array<{travel:Float, a:String, b:String, intersectionMm3:Float}> {
    final parts = components(),
      state = AssemblyState(definition()),
      cache = PosedParts(),
      memo:Map<String, Float> = [],
      rows:Array<{
        travel:Float,
        a:String,
        b:String,
        intersectionMm3:Float
      }> = [];
    final stops = [
      0.0,
      0.625,
      1.25,
      1.875,
      2.5,
      3.125,
      3.75,
      4.375,
      layout.travel / 2,
      layout.travel - 0.625,
      layout.travel
    ];
    defer cache.close();
    for (travel in stops) {
      if (travel >= 0 && travel <= layout.travel) {
        setTravel(state, travel);
        final poses = solvedPoses(state);
        for (i in 0...parts.length) {
          for (j in i + 1...parts.length) {
            final a = parts[i], b = parts[j];
            if (threadedPairs.contains(pair(a.id, b.id))) continue;
            final pa = poses.get(a.id), pb = poses.get(b.id);
            if (pa == null || pb == null) throw "Missing SFU20 pose";
            var relative = F.compose(F.inverse(pa),
              pb),
              key = pair(a.id, b.id) + ":" + rounded(relative),
              volume = memo.get(key);
            if (volume == null) {
              volume = cache.overlap(a.component, pa, b.component, pb);
              memo.set(key, volume);
            }
            rows.push({travel: travel, a: a.id, b: b.id, intersectionMm3: volume});
          }
        }
      }
    }
    return rows;
  }
  static function rounded(p:AssemblyFrame):String return [p.x,
    p.y, p.z, p.qx, p.qy, p.qz, p.qw].map(v -> '${Math.ffloor(v * 1000000 + 0.5)}').join(",");
}
