package materia.tooling.panel;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingPrism.CastingPoint2;
import materia.casting.CastingProfile.CastingSegment;
import materia.tooling.ToolingEnums.CoatedFace;
import materia.tooling.ToolingEnums.ContactFace;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.ToolingEnums.StockDirection;
import materia.tooling.panel.PanelPlan.PanelOperation;
import materia.tooling.panel.PanelPlan.PanelOperationKind;

enum abstract PanelJointKind(String) to String {
  var TabSlot = "tab-slot";
  var Rebate = "rebate";
  var PinBolt = "pin-bolt";
}

enum abstract PanelClosure(String) to String {
  var ExternalClamps = "external-clamps";
  var ThroughBolt = "through-bolt";
  var InternalPocketScrews = "internal-pocket-screws";
}

typedef PanelMatingFit = {
  var fixedOperationId:String;
  var slotWidth:Float;
  var slotThickness:Float;
  var tabWidth:Float;
  var tabThickness:Float;
  var tabCenter:Float;
  var tabSectionY:Float;
  var reliefDiameter:Float;
}

typedef PanelSeatFit = {
  var operationId:String;
  var acrossX:Bool;
  var openingWidth:Float;
  var openingLength:Float;
  var memberWidth:Float;
  var memberLength:Float;
  var thicknessFraction:Float;
  var widthClearance:Float;
  var lengthClearance:Float;
  var reliefDiameter:Float;
}

typedef PanelPinFit = {
  var operationId:String;
  var pinDiameter:Float;
  var openingDiameter:Float;
  var travel:Float;
  var angle:Float;
}

typedef PanelJoint = {
  var id:String;
  var kind:PanelJointKind;
  var fixedId:String;
  var movingId:String;
  var fixedFrame:AssemblyFrame;
  var movingFrame:AssemblyFrame;

  /** Total finished opening minus tab/pin size, not a per-side allowance. */
  var clearance:Float;

  var closure:PanelClosure;
  var liningAllowance:Float;
  var machiningAllowance:Float;
  var fits:Array<PanelMatingFit>;
  var seat:Null<PanelSeatFit>;
  var pins:Array<PanelPinFit>;
}

typedef PanelJointPair = {
  var fixed:PanelPlan;
  var moving:PanelPlan;
  var joint:PanelJoint;
}

typedef TabJointSpec = {
  var id:String;
  var fixedStock:PanelStockSpec;
  var movingStock:PanelStockSpec;
  var fixedWidth:Float;
  var fixedHeight:Float;
  var movingWidth:Float;
  var bodyHeight:Float;
  var offsetX:Float;
  var slotY:Float;
  var tabs:Array<{center:Float, width:Float}>;
  var clearance:Float;
  var routerDiameter:Float;
  var minimumLigament:Float;
  var ?liningAllowance:Float;
  var ?machiningAllowance:Float;
}

typedef PinBoltLayout = {
  var width:Float;
  var height:Float;
  var primary:CastingPoint2;
  var secondary:CastingPoint2;
  var bolt:CastingPoint2;
}

typedef PanelOperationOptions = {
  ?side:MachiningSide,
  ?through:Bool,
  ?relief:Float
}

typedef RebateJointOptions = {
  ?width:Float,
  ?height:Float,
  ?wallHeight:Float,
  ?clearance:Float,
  ?router:Float,
  ?ligament:Float
}

typedef PinBoltOptions = {
  ?pinDiameter:Float,
  ?clearance:Float,
  ?secondaryTravel:Float,
  ?boltHole:Float,
  ?router:Float,
  ?ligament:Float,
  ?layout:PinBoltLayout
}

/** One constructor owns both finished mating geometries and their assembly datums. */
class PanelJoints {
  public static function stock(thickness:Float = 18):PanelStockSpec return {
    materialSpec: "birch plywood",
    nominalThickness: 18,
    measuredThickness: thickness,
    thicknessVariation: 0.1,
    width: 2440,
    height: 1220,
    coatedFace: CoatedFace.Both,
    allowedRotations: [0, 90],
    directionConstraint: StockDirection.Free
  };

  public static function operation(id:String,
      kind:PanelOperationKind,
      contour:Array<CastingSegment>,
      depth:Float,
      tool:Float,
      ?options:PanelOperationOptions):PanelOperation {
    final side = options?.side ?? MachiningSide.PositiveZ;
    return {
      id: id,
      kind: kind,
      contour: contour,
      side: side,
      setupId: side == MachiningSide.PositiveZ ? "front" : "back",
      depth: depth,
      through: options?.through ?? true,
      toolDiameter: tool,
      reliefToolDiameter: options?.relief,
      accessVia: null
    };
  }

  public static function blank(id:String,
      width:Float,
      height:Float,
      stock:PanelStockSpec,
      router:Float = 6,
      ligament:Float = 6):PanelPlan return PanelCodec.copy({
        id: id,
        revision: 1,
        stock: stock,
        operations: [operation("outline",
          OutsideProfile,
          PanelContours.rectangle(0, 0, width, height),
          stock.measuredThickness,
          router)],
        minimumLigament: ligament,
        contactOpenings: [],
        contactFace: ContactFace.None,
        labelSide: MachiningSide.PositiveZ,
        labelX: width / 2,
        labelY: height - 12
      });

  public static function tabSlot(s:TabJointSpec, roundedTips:Bool = false):PanelJointPair {
    if (s.tabs == null || s.tabs.length < 1
      || s.tabs.length > 16 || !Math.isFinite(s.clearance) || s.clearance < 0) {
      throw "Invalid tab joint";
    }
    final fixed = blank(materia.tooling.ToolingIds.derive("", s.id, "-bed"),
      s.fixedWidth,
      s.fixedHeight,
      s.fixedStock,
      s.routerDiameter,
      s.minimumLigament);
    final t = s.fixedStock.measuredThickness;
    final mt = s.movingStock.measuredThickness;
    final lining = s.liningAllowance ?? 0.0;
    final machining = s.machiningAllowance ?? 0.0;
    validateClearance(s.clearance, s.movingStock.thicknessVariation, lining, machining);
    final movingBase = blank(materia.tooling.ToolingIds.derive("", s.id, "-wall"),
      s.movingWidth,
      s.bodyHeight + t,
      s.movingStock,
      s.routerDiameter,
      s.minimumLigament);
    final tabs = s.tabs.copy();
    tabs.sort((a, b) -> std.Comparison.compare(a.center, b.center));
    final points = [{x: 0.0, y: t}];
    var last = 0.0;
    for (i in 0...tabs.length) {
      final tab = tabs[i];
      final left = tab.center - tab.width / 2;
      final right = tab.center + tab.width / 2;
      if (!Math.isFinite(tab.center) || !Math.isFinite(tab.width) || tab.width < s.routerDiameter + s.minimumLigament
        || left - last < s.minimumLigament + s.routerDiameter || s.movingWidth - right
        < s.minimumLigament + s.routerDiameter) {
        throw "Tab leaves insufficient root or edge ligament";
      }
      points.push({x: left, y: t});
      points.push({x: left, y: 0});
      points.push({x: right, y: 0});
      points.push({x: right, y: t});
      last = right;
      fixed.operations.push(operation('slot-$i',
        InsideProfile,
        PanelContours.relievedRectangle(s.offsetX + tab.center,
        s.slotY,
        tab.width + s.clearance,
        mt + s.clearance,
        s.routerDiameter / 2),
        t,
        s.routerDiameter, {
          side: MachiningSide.PositiveZ,
          through: true,
          relief: s.routerDiameter
        }));
    }
    points.push({x: s.movingWidth, y: t});
    points.push({x: s.movingWidth, y: t + s.bodyHeight});
    points.push({x: 0, y: t + s.bodyHeight});
    final moving:PanelPlan = {
      id: movingBase.id,
      revision: movingBase.revision,
      stock: movingBase.stock,
      operations: [operation("outline",
        OutsideProfile,
        PanelContours.relievedPolygon(points, s.routerDiameter / 2, roundedTips),
        mt,
        s.routerDiameter, {
          side: MachiningSide.PositiveZ,
          through: true,
          relief: s.routerDiameter
        })],
      minimumLigament: movingBase.minimumLigament,
      contactFace: movingBase.contactFace,
      contactOpenings: movingBase.contactOpenings,
      labelSide: movingBase.labelSide,
      labelX: movingBase.labelX,
      labelY: movingBase.labelY
    };
    final joint:PanelJoint = {
      id: s.id,
      kind: TabSlot,
      fixedId: fixed.id,
      movingId: moving.id,
      clearance: s.clearance,
      closure: ExternalClamps,
      liningAllowance: lining,
      machiningAllowance: machining,
      seat: null,
      pins: [],
      fits: [for (i in 0...tabs.length) {
        fixedOperationId: 'slot-$i',
        slotWidth: tabs[i].width + s.clearance, slotThickness: mt + s.clearance, tabWidth: tabs[i].width,
        tabThickness: mt, tabCenter: tabs[i].center, tabSectionY: t / 2, reliefDiameter: s.routerDiameter
      }],
      fixedFrame: F.fromRotationMatrix(s.offsetX + tabs[0].center,
        s.slotY, t / 2, [1, 0, 0, 0, 0, -1, 0, 1, 0]),
      movingFrame: F.translation(tabs[0].center,
        t / 2,
        mt / 2)
    };
    return {fixed: PanelCodec.copy(fixed), moving: PanelCodec.copy(moving), joint: joint};
  }

  public static function rebate(id:String,
      stock:PanelStockSpec,
      ?options:RebateJointOptions):PanelJointPair {
    final width = options?.width ?? 160.0;
    final height = options?.height ?? 100.0;
    final wallHeight = options?.wallHeight ?? 90.0;
    final clearance = options?.clearance ?? 0.2;
    final router = options?.router ?? 6.0;
    final ligament = options?.ligament ?? 6.0;
    validateClearance(clearance, stock.thicknessVariation, 0, 0);
    final t = stock.measuredThickness;
    final depth = t / 2;
    if (depth < ligament || t < router) throw "Rebate leaves insufficient shelf";
    final fixedBase = blank(materia.tooling.ToolingIds.derive("", id, "-shelf"), width, height, stock, router,
      ligament);
    fixedBase.operations.push(operation("edge-rebate",
      Rebate,
      PanelContours.rectangle(width - t - clearance, 0, t + clearance, height),
      depth,
      router, {
        side: MachiningSide.PositiveZ,
        through: false
      }));
    final fixed:PanelPlan = {
      id: fixedBase.id,
      revision: fixedBase.revision,
      stock: fixedBase.stock,
      operations: fixedBase.operations,
      minimumLigament: fixedBase.minimumLigament,
      contactFace: ContactFace.NegativeZ,
      contactOpenings: fixedBase.contactOpenings,
      labelSide: fixedBase.labelSide,
      labelX: fixedBase.labelX,
      labelY: fixedBase.labelY
    };
    final moving = blank(materia.tooling.ToolingIds.derive("", id, "-return"),
      height,
      wallHeight,
      stock,
      router,
      ligament);
    final joint:PanelJoint = {
      id: id,
      kind: PanelJointKind.Rebate,
      fixedId: fixed.id,
      movingId: moving.id,
      clearance: clearance,
      closure: ExternalClamps,
      liningAllowance: 0,
      machiningAllowance: 0,
      fits: [],
      pins: [],
      seat: {
        operationId: "edge-rebate",
        acrossX: true,
        openingWidth: t + clearance,
        openingLength: height,
        memberWidth: t,
        memberLength: height,
        thicknessFraction: 1,
        widthClearance: clearance,
        lengthClearance: 0,
        reliefDiameter: 0
      },
      fixedFrame: F.fromRotationMatrix(width - t, 0, depth, [0, 0, 1, 1, 0, 0, 0, 1, 0]),
      movingFrame: F.identity()
    };
    return {fixed: PanelCodec.copy(fixed), moving: PanelCodec.copy(moving), joint: joint};
  }

  public static function pinBolt(id:String,
      stock:PanelStockSpec,
      ?options:PinBoltOptions):PanelJointPair {
    final pinDiameter = options?.pinDiameter ?? 6.0;
    final clearance = options?.clearance ?? 0.15;
    final secondaryTravel = options?.secondaryTravel ?? 2.0;
    final boltHole = options?.boltHole ?? 7.0;
    final router = options?.router ?? 6.0;
    final ligament = options?.ligament ?? 6.0;
    final layout = options?.layout;
    if (!Math.isFinite(clearance)
      || clearance < 0 || !Math.isFinite(secondaryTravel) || secondaryTravel <= 0 || !Math.isFinite(pinDiameter)
      || pinDiameter <= 0 || !Math.isFinite(boltHole) || boltHole <= 0) {
      throw "Invalid pin/bolt fit";
    }
    final l = layout ?? {
      width: 180.0, height: 110.0, primary: {x: 40.0, y: 35.0}, secondary: {x: 140.0, y: 35.0}, bolt: {
        x: 90.0,
        y: 65.0
      }
    };
    final dx = l.secondary.x - l.primary.x;
    final dy = l.secondary.y - l.primary.y;
    if (!Math.isFinite(dx)
      || !Math.isFinite(dy) || Math.sqrt(dx * dx + dy * dy) < 1e-7) {
      throw "Pin centers must be distinct";
    }
    final angle = Math.atan2(dy, dx);
    final fixed = blank(materia.tooling.ToolingIds.derive("",
      id, "-lower"), l.width, l.height, stock, router, ligament);
    final moving = blank(materia.tooling.ToolingIds.derive("", id, "-upper"),
      l.width,
      l.height,
      stock,
      router,
      ligament);
    final t = stock.measuredThickness;
    for (p in [fixed, moving]) {
      final d = pinDiameter + clearance;
      p.operations.push(operation("primary-pin", Drill, PanelContours.circle(l.primary.x, l.primary.y, d / 2), t, d));
      p.operations.push(operation("secondary-pin",
        p == fixed ? Drill : InsideProfile,
        p == fixed ? PanelContours.circle(l.secondary.x, l.secondary.y,
        d / 2) : PanelContours.placed(PanelContours.obround(0, 0, d + secondaryTravel, d),
        angle,
        l.secondary.x,
        l.secondary.y),
        t,
        p == fixed ? d : router));
      p.operations.push(operation("closure-bolt",
        Drill,
        PanelContours.circle(l.bolt.x, l.bolt.y, boltHole / 2),
        t,
        boltHole));
    }
    final joint:PanelJoint = {
      id: id,
      kind: PinBolt,
      fixedId: fixed.id,
      movingId: moving.id,
      clearance: clearance,
      closure: ThroughBolt,
      liningAllowance: 0,
      machiningAllowance: 0,
      fits: [],
      seat: null,
      pins: [
        {
          operationId: "primary-pin",
          pinDiameter: pinDiameter,
          openingDiameter: pinDiameter + clearance,
          travel: 0,
          angle: 0
        },
        {
          operationId: "secondary-pin",
          pinDiameter: pinDiameter,
          openingDiameter: pinDiameter + clearance,
          travel: secondaryTravel,
          angle: angle
        }
      ],
      fixedFrame: F.translation(l.primary.x, l.primary.y, t),
      movingFrame: F.translation(l.primary.x, l.primary.y, 0)
    };
    return {fixed: PanelCodec.copy(fixed), moving: PanelCodec.copy(moving), joint: joint};
  }

  public static function validateClearance(clearance:Float, variation:Float, lining:Float, machining:Float):Void {
    for (value in [clearance,
      variation, lining, machining]) {
      if (!Math.isFinite(value) || value < 0) throw "Invalid joint allowance";
    }
    if (clearance + 1e-8 < variation + lining + machining) throw "Joint clearance below stock variation and allowances";
  }

  public static function movingPose(joint:PanelJoint, fixedPose:AssemblyFrame):AssemblyFrame return F.compose(fixedPose,
    F.compose(joint.fixedFrame, F.inverse(joint.movingFrame)));
}
