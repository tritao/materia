package materia.machine.motion;

import materia.cad.parametric.HoleSpec.HoleKind;
import materia.machine.component.BoltedFace;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.ManufacturingRoute;
import materia.machine.component.PartNumbers;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.BoltedFace.BoltHole;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.component.GroundStock;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.collections.ReadonlyArray;
import std.thread.Once;

/** Ground base, full-length side walls and plain carriage. All fastening bores come from the
 * joints. The carrier meets the nut's outer face: only the screw passes it. */
class ScrewLinearModulePart extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final spec:ScrewLinearModuleSpec;
  public final role:String;
  public static final ROLES:ReadonlyArray<String> = [
    "base",
    "wallLeft",
    "wallRight",
    "carriage",
    "nutCarrier",
    "stopFront",
    "stopRear",
    "scaleHeadCarrier",
    "fixedPad",
    "floatingPad",
    "scaleSpacer"
  ];
  public static function parameters():Array<ComponentParameter> return [
    P.choice("role", ROLES, "base"),
    P.text("profile", "HGH15CA"),
    P.length("stroke", 20),
    P.length("railSpacing", 150),
    P.length("blockSpacing", 80),
    P.length("overtravel", 5),
    P.scalar("hostLength", 0),
    P.scalar("hostWidth", 0)
  ];
  public static function recipeType():ComponentType return recipe.get(() -> ComponentType("machinekit.motion.screw-linear-module-part",
    parameters(), v -> ScrewLinearModulePart(v), false, {materialEditable: false})
    .versioned(5).numbered(numberFor).procured(_ -> Make("ground plate/flat bar, cut and joint-drilled"))
    .requiring(v -> {
      final r = P.resolve(parameters(), v);
      routeFor(specOf(r), r.token("role")).requirements();
    }));
  static function numberFor(v:ComponentValues):String {
    final keys = [v.token("profile")];
    for (k in ["stroke", "railSpacing", "blockSpacing", "overtravel", "hostLength", "hostWidth"])
      keys.push(ComponentNumberKey.encode(v.number(k)));
    return PartNumbers.geometry("SCREW-MODULE", v.token("role"), keys.join("|"));
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    spec = specOf(v);
    role = v.token("role");
    super(numberFor(v), "Precision screw module " + role, "steel", false, v);
    addFacet(routeFor(spec, role));
    addFacet(EngineeringMetadata.assumed("Stock tolerances and process acceptance unqualified"));
    addConnector("mount", Mount, F.identity());
    addConnector("interface", Mount, isScaleSpacer() ? F.translation(0, 0, ScrewLinearModuleSpec.SCALE_PACKING)
      : F.translation(spec.carriageCentre, 0, spec.carriageBottom() + spec.carriageThickness));
  }
  static function specOf(v:ComponentValues):ScrewLinearModuleSpec return ScrewLinearModuleSpec(v.token("profile"),
    v.number("stroke"), v.number("railSpacing"),
    v.number("blockSpacing"), v.number("overtravel"), v.number("hostLength"), v.number("hostWidth"));
  /** The ground stock a role is made from and how it is finished: a function of the module spec, so the recipe's requirements need no part. */
  static function routeFor(spec:ScrewLinearModuleSpec, role:String):ManufacturingRoute {
    final spacer = role == "scaleSpacer";
    final pad = role == "fixedPad" || role == "floatingPad";
    final stock = if (spacer) GroundStock.bar(40, 8) else if (pad) GroundStock.bar(GroundStock.barWidths().filter(w -> w
      >= padBounds(spec, (if (role == "fixedPad") "fixed" else "floating")).maxY * 2)[0],
      3) else if (role == "scaleHeadCarrier") GroundStock.bar(headCarrierStockWidth(spec),
      GroundStock.atLeast("flat bar", spec.carriageBottom() - headCarrierBottom(spec)))
      else if (role.startsWith("wall")) GroundStock.bar(Math.max(spec.wallWidth, spec.wallHeight),
      Math.min(spec.wallWidth, spec.wallHeight)) else if (role.startsWith("stop")) GroundStock.bar(60,
      20) else if (role == "nutCarrier") GroundStock.bar(spec.carrierWidth,
      spec.carrierThickness) else GroundStock.plate(GroundStock.STEEL,
      (if (role == "carriage") spec.carriageThickness else spec.baseThickness));
    return ManufacturingRoute.groundStock(stock, [{
      name: if (spacer) "finish scale-housing packing to 7 mm from 8 mm ground stock; ASSUMED supplier capability"
        else if (pad) "finish matched support packing to 2 mm from 3 mm ground stock; ASSUMED supplier capability"
        else "joint interfaces; inspect stock before assembly, supplier-finish failing small faces",
      tolerance: 0.01,
      roughnessRa: 0.8
    }]);
  }
  override public function componentType():Null<ComponentType> return recipeType();
  public static function plane(x:Float, y:Float, z:Float, into:Float):AssemblyFrame return BoltedFace.frameOf({
    x: x,
    y: y,
    z: z
  }, {
    x: 0.0,
    y: 0,
    z: into
  }, {
    x: 1.0,
    y: 0,
    z: 0
  });
  function isScaleSpacer():Bool return role == "scaleSpacer";
  function isPad():Bool return role == "fixedPad" || role == "floatingPad";
  function side():Int return role.endsWith("Left") ? -1 : 1;
  public function carrierFace(into:Float):AssemblyFrame return BoltedFace.frameOf({
    x: spec.centre + spec.carrierThickness / 2,
    y: 0.0,
    z: spec.axisHeight()
  }, {
    x: into,
    y: 0.0,
    z: 0
  }, {
    x: 0.0,
    y: 0,
    z: 1
  });
  public static function carrierPins():Array<BoltHole> return [{x: 0.0, y: -20.0}, {x: 0.0, y: 20.0}];
  public static function carrierBolts():Array<BoltHole> return [{x: 0.0, y: -33.0}, {x: 0.0, y: 33.0}];
  public function stopCentre():{x:Float, y:Float} {
    final front = role.startsWith("stopFront"), half = spec.stroke / 2 + spec.overtravel;
    return {x: spec.centre + (front ? -1 : 1) * (half + spec.carrierThickness / 2 + 20), y: 42.0};
  }
  override public function fasteningFaces():Array<BoltedFace> {
    final s = spec;
    final faces:Array<BoltedFace>= [];
    if (isPad() || isScaleSpacer()) return faces;
    if (role == "base") {
      // Non-overlapping receiver footprints, independently indicated and pinned.
      for (support in ["fixed", "floating"]) {
        final points = [for (h in s.drive.seatHoles(s.axis(), s.screwLength)) if (h.support == support
          && h.kind == "tapped") h.position];
        var lo = 1e9;
        var hi = -1e9;
        for (p in points) {
          lo = Math.min(lo, p.x);
          hi = Math.max(hi, p.x);
        }
        faces.push(BoltedFace.drilledToSuit(support, plane((lo + hi) / 2, 0, s.baseThickness, -1), hi - lo + 18,
          s.drive.fixed.spec.width + 10, 12, s.baseThickness, {
            material: BoltedFace.ThreadMaterial.Steel,
            size: "M6",
            through: true
          }));
      }
      for (side in [-1, 1]) {
        faces.push(BoltedFace.drilledToSuit("wall" + side,
          plane(s.carriageCentre, s.wallY(side), s.baseThickness, -1), s.baseMax - s.baseMin, s.wallWidth, 12,
          s.baseThickness, {material: BoltedFace.ThreadMaterial.Steel, size: "M6", through: true}));
      }
      for (r in ROLES) {
        if (r.startsWith("stop")) {
          final temporary = ScrewLinearModulePart(s.values().setToken("role", r));
          final p = temporary.stopCentre();
          faces.push(BoltedFace.drilledToSuit(r, plane(p.x, p.y, s.baseThickness, -1), 40, 20, 12, s.baseThickness, {
            material: BoltedFace.ThreadMaterial.Steel,
            size: "M6",
            through: true
          }));
        }
      }
      faces.push(BoltedFace.drilledToSuit("host", plane((s.baseMin + s.baseMax) / 2, 0, 0, 1), s.baseMax - s.baseMin,
        s.baseWidth, 12, s.baseThickness, {material: BoltedFace.ThreadMaterial.Steel, size: "M8"}));
    } else if (role.startsWith("wall")) {
      final y = s.wallY(side());
      final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get("M6");
      faces.push(BoltedFace.clamped("stock-base", plane(s.carriageCentre, y, s.baseThickness, 1),
        [for (x in s.wallBolts()) {
          x: x - s.carriageCentre,
          y: 0.0
        }], screw.clearanceMedium, s.wallHeight - 7, {
          size: "M6",
          recess: {
            diameter: screw.counterboreDiameter,
            depth: 7
          },
          drawn: false
        }));
      faces.push(BoltedFace.drilledToSuit("rail",
        plane(s.carriageCentre, s.railY(side()), s.baseThickness + s.wallHeight, -1), s.baseMax - s.baseMin,
        s.wallWidth, 10, s.wallHeight, {material: BoltedFace.ThreadMaterial.Steel, size: s.guide.railMountScrew.size}));
      if (side() < 0) {
        faces.push(BoltedFace.drilledToSuit("scale", BoltedFace.frameOf({
          x: s.scaleStart() - s.scaleHousing.overallLength() / 2,
          y: s.wallY(-1) - s.wallWidth / 2,
          z: s.baseThickness + s.scaleMountHeight()
        }, {
          x: 0.0,
          y: 1,
          z: 0
        }, {
          x: -1.0,
          y: 0,
          z: 0
        }), s.scaleHousing.overallLength(), s.wallHeight, 14, s.wallWidth, {
          material: BoltedFace.ThreadMaterial.Steel,
          size: "M8"
        }));
      }
    } else if (role == "carriage") {
      final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get(s.guide.blockMountThread);
      for (side in [-1, 1]) {
        for (row in [-1, 1]) {
          faces.push(BoltedFace.clamped("block" + side + row,
            plane(s.carriageCentre + row * s.blockSpacing / 2, s.railY(side), s.carriageBottom(), 1),
            [for (x in [-1, 1]) for (y in [-1, 1]) {
              x: x * s.guide.blockHoleSpacingAlong / 2,
              y: y * s.guide.blockHoleSpacingAcross / 2
            }], screw.clearanceMedium, s.carriageThickness - (screw.headHeight + 0.2), {
              size: s.guide.blockMountThread,
              recess: {
                diameter: screw.counterboreDiameter,
                depth: screw.headHeight + 0.2
              },
              drawn: false
            }));
        }
      }
      final carrierScrew = materia.machine.standard.SocketHeadCapScrew.catalog().get("M6");
      faces.push(BoltedFace.clamped("nut-carrier", plane(s.centre, 0, s.carriageBottom(), 1), carrierBolts(),
        carrierScrew.clearanceMedium, s.carriageThickness - carrierScrew.counterboreDepth, {
          size: "M6",
          recess: {
            diameter: carrierScrew.counterboreDiameter,
            depth: carrierScrew.counterboreDepth
          },
          drawn: false
        }));
      final headScrew = materia.machine.standard.SocketHeadCapScrew.catalog().get("M4");
      faces.push(BoltedFace.clamped("scale-head-carrier",
        plane(s.scaleMountX(), s.scaleMountY(), s.carriageBottom(), 1), [
          {x: 0.0, y: -10.0},
          {x: 0.0, y: 10.0}
        ], headScrew.clearanceMedium, s.carriageThickness - headScrew.counterboreDepth, {
          size: "M4",
          recess: {
            diameter: headScrew.counterboreDiameter,
            depth: headScrew.counterboreDepth
          },
          drawn: false
        }));
      faces.push(BoltedFace.drilledToSuit("host",
        plane(s.carriageCentre, s.carriageMaxY() - s.carriageWidth / 2, s.carriageBottom() + s.carriageThickness, -1),
        s.carriageLength, s.carriageWidth, 8, s.carriageThickness, {material: BoltedFace.ThreadMaterial.Steel}));
    } else if (role == "nutCarrier") {
      faces.push(BoltedFace.drilledToSuit("nut", carrierFace(-1), 2 * s.carrierReach(), s.carrierWidth,
        s.carrierThickness, s.carrierThickness,
        {material: BoltedFace.ThreadMaterial.Steel, size: "M5", through: true}));
      faces.push(BoltedFace.drilledToSuit("carriage", plane(s.centre, 0, s.carriageBottom(), -1), s.carrierThickness,
        s.carrierWidth, 10, s.carrierHeight(), {material: BoltedFace.ThreadMaterial.Steel, size: "M6"}));
    } else if (role == "scaleHeadCarrier") {
      faces.push(BoltedFace.drilledToSuit("carriage", plane(s.scaleMountX(), s.scaleMountY(), s.carriageBottom(), -1),
        16, 28, 10, s.carriageBottom() - headCarrierBridgeBottom(s), {
          material: BoltedFace.ThreadMaterial.Steel,
          size: "M4"
        }));
      final headFrame = F.compose(F.compose(s.scalePose(true), s.scaleHead.fasteningFaces()[0].frame),
        F.translation(s.scaleHead.series.headHoleOffset, 0, 0));
      faces.push(BoltedFace.drilledToSuit("head", F.compose(headFrame, F.fromRotationMatrix(0, 0, 0, [
        1.0,
        0,
        0,
        0,
        -1,
        0,
        0,
        0,
        -1
      ])), 80, 24, 10, 12, {
        material: BoltedFace.ThreadMaterial.Steel,
        size: "M4"
      }));
    } else {
      final p = stopCentre();
      final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get("M6");
      faces.push(BoltedFace.clamped("base", plane(p.x, p.y, s.baseThickness, 1),
        [{x: -10.0, y: 0.0}, {x: 10.0, y: 0.0}], screw.clearanceMedium, 13, {
          size: "M6",
          recess: {
            diameter: screw.counterboreDiameter,
            depth: 7
          },
          drawn: false
        }));
    }
    return faces;
  }
  override public function pinnedFaces():Array<PinnedFace> {
    final s = spec;
    final faces:Array<PinnedFace>= [];
    if (role == "base") {
      for (support in ["fixed", "floating"]) {
        final points = [for (h in s.drive.seatHoles(s.axis(), s.screwLength)) if (h.support == support
          && h.kind == "dowel") h.position];
        faces.push(PinnedFace.atPoints(support, plane(0, 0, s.baseThickness, -1), points,
          SupportedScrewDrive.DOWEL_DIAMETER, s.baseThickness, {through: s.baseThickness <= 12}));
      }
      for (r in ["stopFront", "stopRear"]) {
        final temporary = ScrewLinearModulePart(s.values().setToken("role", r));
        final p = temporary.stopCentre();
        faces.push(PinnedFace(r, plane(p.x, p.y, s.baseThickness, -1), [{x: 0.0, y: -4.0}, {x: 0.0, y: 4.0}], 4,
          6));
      }
      for (side in [-1, 1]) {
        faces.push(PinnedFace("wall" + side,
          plane(s.carriageCentre, s.wallY(side), s.baseThickness, -1), [for (x in s.wallPins()) {
            x: x - s.carriageCentre,
            y: 0.0
          }], 4, 6));
      }
    } else if (role.startsWith("wall")) {
      faces.push(PinnedFace("base",
        plane(s.carriageCentre, s.wallY(side()), s.baseThickness, 1), [for (x in s.wallPins()) {
          x: x - s.carriageCentre,
          y: 0.0
        }], 4, 6));
    }
    else if (role.startsWith("stop")) {
      final p = stopCentre();
      faces.push(PinnedFace("base", plane(p.x, p.y, s.baseThickness, 1), [{x: 0.0, y: -4.0}, {x: 0.0, y: 4.0}], 4,
        6));
    }
    else if (role == "carriage" || role == "nutCarrier") {
      faces.push(PinnedFace("carrier",
        plane(s.centre, 0, s.carriageBottom(), role == "carriage" ? 1 : -1), carrierPins(), 6, 8));
    }
    return faces;
  }
  public static function padBounds(s:ScrewLinearModuleSpec, support:String):{
    minX:Float,
    maxX:Float,
    minY:Float,
    maxY:Float
  } {
    var lo = 1e9, hi = -1e9;
    var width = support == "fixed" ? s.drive.fixed.spec.width : s.drive.floating.width;
    for (h in s.drive.seatHoles(s.axis(), s.screwLength)) {
      if (h.support == support && h.kind == "tapped") {
        lo = Math.min(lo, h.position.x);
        hi = Math.max(hi, h.position.x);
        final thread = h.thread;
        if (thread == null) throw 'Tapped support hole missing thread size on "$support"';
        final bolt = materia.machine.standard.SocketHeadCapScrew.catalog().get(thread);
        width = Math.max(width,
          2 * (Math.abs(h.position.y) + materia.machine.component.MountingFace.EDGE_DIAMETERS * bolt.diameter));
      }
    }
    // Extend the BF pad toward the free end for a full bearing seat, away from nut travel.
    return {minX: lo - (support == "floating" ? 16 : 9), maxX: hi + 9, minY: -width / 2, maxY: width / 2};
  }
  static function headCarrierStockWidth(s:ScrewLinearModuleSpec):Float {
    final width = Math.max(s.scaleFootMaxY(), s.scaleCarrierY() + 6) - Math.min(s.scaleFootMaxY() - 44,
      s.scaleCarrierY() - 6);
    for (stock in GroundStock.barWidths()) {
      if (stock >= width) return stock;
    }
    throw "No ground bar width for the head bracket";
  }
  public static function headCarrierBottom(s:ScrewLinearModuleSpec):Float return s.scaleHeadTop()
    - s.scaleHead.series.headWidth - s.scaleHousing.gap() + ScrewLinearModuleSpec.GAP + 0.2;
  public static function headCarrierBridgeBottom(s:ScrewLinearModuleSpec):Float return s.baseThickness + s.wallHeight
    + s.guide.railHeight + ScrewLinearModuleSpec.GAP + 0.2;
  override public function hasGeometry():Bool return true;

  /** The role's plain stock shape; the bores its joints call for are machined into it afterwards (`machine`). */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final s = spec;
    if (role == "base") {
      return b.label(b.boxBetween(s.baseMin, s.baseMax, -s.baseWidth / 2, s.baseWidth / 2, 0,
        s.baseThickness), "Base");
    }
    if (isScaleSpacer()) {
      final top = ScrewLinearModuleSpec.SCALE_PACKING;
      return b.label(b.holes(b.boxBetween(-20, 20, -15, 15, 0, top), [{
        frame: F.identity(),
        x: 0,
        y: 0,
        diameter: 8.4,
        depth: top,
        through: true,
        kind: Clearance({}),
        name: "bolt"
      }]),
        "Scale spacer");
    }
    if (isPad()) {
      final support = role == "fixedPad" ? "fixed" : "floating";
      final p = padBounds(s, support);
      final catalog = materia.machine.standard.SocketHeadCapScrew.catalog();
      // Drilled from the base it sits on, up through the packing.
      final holes:Array<HoleSpec>=
        [for (k => h in [for (h in s.drive.seatHoles(s.axis(), s.screwLength)) if (h.support == support) h])
        {frame: F.translation(0, 0, s.baseThickness),
        x: h.position.x,
        y: h.position.y,
        diameter: if (h.kind == "dowel") h.diameter else {
          final thread = h.thread;
          if (thread == null) throw 'Support bolt hole missing thread size on "$support"';
          catalog.get(thread).clearanceMedium;
        },
          depth: s.supportLift,
          through: true,
          kind: h.kind == "dowel" ? Dowel : Clearance({}),
          name: (h.kind == "dowel" ? "dowel" : "bolt") + (k + 1)}];
      return b.label(b.holes(b.boxBetween(p.minX, p.maxX, p.minY, p.maxY, s.baseThickness,
        s.baseThickness + s.supportLift), holes), "Support pad");
    }
    if (role.startsWith("wall")) {
      return b.label(b.boxBetween(s.baseMin, s.baseMax,
        s.wallY(side()) - s.wallWidth / 2, s.wallY(side()) + s.wallWidth / 2,
        s.baseThickness, s.baseThickness + s.wallHeight), "Wall");
    }
    if (role == "carriage") {
      return b.label(b.boxBetween(s.carriageCentre - s.carriageLength / 2,
        s.carriageCentre + s.carriageLength / 2, s.carriageMaxY() - s.carriageWidth,
        s.carriageMaxY(), s.carriageBottom(), s.carriageBottom() + s.carriageThickness), "Carriage");
    }
    if (role == "nutCarrier") {
      // The screw passes through along +X.
      final face = F.fromRotationMatrix(s.centre - s.carrierThickness / 2, 0, s.axisHeight(),
        [0, 0, 1, 1, 0, 0, 0, 1, 0]);
      return b.label(b.holes(b.boxBetween(s.centre - s.carrierThickness / 2, s.centre + s.carrierThickness / 2,
        -s.carrierWidth / 2, s.carrierWidth / 2,
        s.axisHeight() - s.carrierReach(), s.carriageBottom()), [{
          frame: face,
          x: 0,
          y: 0,
          diameter: BallNut().screwDiameter + 2 * (ScrewLinearModuleSpec.GAP + 0.2),
          depth: s.carrierThickness,
          through: true,
          kind: Clearance({}),
          name: "screw"
        }]), "Nut carrier");
    }
    if (role == "scaleHeadCarrier") {
      return b.label(b.unionAll([
        b.boxBetween(Math.min(s.scaleCentre - 60, s.scaleMountX() - 8), s.scaleCentre + 50, s.scaleCarrierY() - 6,
          s.scaleCarrierY() + 6, headCarrierBottom(s), s.carriageBottom()),
        b.boxBetween(s.scaleMountX() - 8, s.scaleMountX() + 8, s.scaleFootMaxY() - 44, s.scaleFootMaxY(),
          headCarrierBridgeBottom(s), s.carriageBottom())
      ]), "Head carrier");
    }
    final p = stopCentre();
    return b.label(b.boxBetween(p.x - 20, p.x + 20, p.y - 10, p.y + 10, s.baseThickness, s.baseThickness + 20), "Stop");
  }
}
