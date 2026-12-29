package materia.tooling.casting;

import materia.assembly.AssemblyFrames as F;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.ToolingRecipe;
import materia.tooling.casting.CastingMoldPlan.CastingMoldCore;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.casting.CastingMoldPlan.PenetrationPlan;
import materia.tooling.casting.CoreSupport;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.casting.CoreSupport.SupportHardware;
import materia.tooling.panel.PanelAssemblyPlan.PanelPlacement;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelPlan;

private typedef BridgeRegistration = {
  var receiver:PanelPlan;
  var bridge:PanelPlan;
  var receiverOrigin:{x:Float, y:Float};
  var bridgeOrigin:{x:Float, y:Float};
  var pin:{x:Float, y:Float};
  var bolt:{x:Float, y:Float};
  var secondary:Bool;
  var angle:Float;
  var receiverPinId:String;
  var bridgePinId:String;
  var receiverBoltId:String;
  var bridgeBoltId:String;
}

typedef SocketFootContact = {
  var foam:{x:Float, y:Float, width:Float, depth:Float};
  var cavityContact:{x:Float, y:Float, width:Float, depth:Float};
  var baseZ:Float;
  var contactZ:Float;
}

private typedef SupportHardwareSpec = {
  var pinId:String;
  var boltId:String;
  var pin:{x:Float, y:Float};
  var bolt:{x:Float, y:Float};
  var z:Float;
  var attachments:Array<String>;
}

/** Two explicit support templates; neither establishes adhesive or structural qualification. */
class CoreSupports {
  public static function specification(kind:CoreSupportKind, r:ToolingRecipe):CoreSupport return {
    kind: kind,
    assemblyByLayer: false,
    breakoutAfterLift: false,
    adhesiveSpec: r.adhesiveSpec,
    adhesiveThickness: r.adhesiveLineThickness,
    fitClearance: r.jointClearance,
    embedDepth: 0,
    bondAreaMm2: 0,
    bridgeBondAreaMm2: 0,
    clampBearingAreaMm2: 0,
    socketOperationId: null,
    registrationProfiles: [],
    foot: null,
    panelIds: [],
    bondedPanelIds: [],
    hardware: [],
    padClosure: kind == Bridge ? materia.tooling.panel.PanelJoints.PanelClosure.ExternalClamps : null
  };

  public static function cutting(b:MoldBox,
      axis:materia.tooling.ToolingRecipe.CoreWireAxis):materia.tooling.casting.CoreSupport.CoreCutting {
    final v = switch axis {
      case X:
        {x: 1.0, y: 0.0, z: 0.0};
      case Y:
        {x: 0.0, y: 1.0, z: 0.0};
      case Z:
        {x: 0.0, y: 0.0, z: 1.0};
      default:
        throw "Invalid core wire axis";
    };
    return {
      solid: MoldRegions.box({x: 0, y: 0, z: 0, width: b.width, depth: b.depth, height: b.height}),
      block: {x: 0, y: 0, z: 0, width: b.width, depth: b.depth, height: b.height},
      stockToMold: F.translation(b.x, b.y, b.z),
      wireDirection: v,
      entryFace: {origin: {x: 0, y: 0, z: 0}, normal: {x: -v.x, y: -v.y, z: -v.z}},
      exitFace: {origin: {x: v.x * b.width, y: v.y * b.depth, z: v.z * b.height}, normal: {x: v.x, y: v.y, z: v.z}}
    };
  }

  /** A line/arc prism is ruled exactly along its extrusion. Orient that axis
   * onto the declared stock wire axis; bounds describe only the blank. The
   * caller selects stock and layers, without applying kerf compensation.
   */
  public static function prismCutting(profile:Array<materia.casting.CastingProfile.CastingSegment>,
      depth:Float,
      coreToMold:materia.assembly.AssemblyRecord.AssemblyFrame,
      axis:materia.tooling.ToolingRecipe.CoreWireAxis):materia.tooling.casting.CoreSupport.CoreCutting {
    if (!Math.isFinite(depth) || depth <= 0) throw "Invalid core cutting depth";
    profile = materia.casting.CastingProfile.CastingProfileCodec
      .snapshot(materia.project.CanonicalJson.toJsonValue(profile));
    materia.assembly.AssemblyCodec.validateFrame(coreToMold);
    final bounds = materia.casting.CastingProfileGeometry.bounds(profile);
    var dimensions:Array<Float>;
    var rotation:Array<Float>;
    switch axis {
      case X:
        dimensions = [depth, bounds.width, bounds.height];
        rotation = [0, 1, 0, 0, 0, 1, 1, 0, 0];
      case Y:
        dimensions = [bounds.height, depth, bounds.width];
        rotation = [0, 0, 1, 1, 0, 0, 0, 1, 0];
      case Z:
        dimensions = [bounds.width, bounds.height, depth];
        rotation = [1, 0, 0, 0, 1, 0, 0, 0, 1];
      default:
        throw "Invalid core wire axis";
    }
    final stockToCore = F.fromRotationMatrix(bounds.x, bounds.y, 0, rotation);
    final base = cutting({x: 0, y: 0, z: 0, width: dimensions[0], depth: dimensions[1], height: dimensions[2]}, axis);
    return {
      solid: materia.casting.CastingRegion.Placed({
        solid: materia.casting.CastingFeature.CastingGeometrySolid.Prism(profile, depth),
        pose: F.inverse(stockToCore)
      }),
      block: base.block,
      stockToMold: F.compose(coreToMold, stockToCore),
      wireDirection: base.wireDirection,
      entryFace: base.entryFace,
      exitFace: base.exitFace
    };
  }

  public static function validateCutting(actual:materia.tooling.casting.CoreSupport.CoreCutting,
      b:MoldBox,
      r:ToolingRecipe):Void {
    if (materia.tooling.ToolingCodec.canonical(actual) != materia.tooling.ToolingCodec.canonical(cutting(b,
      r.coreWireAxis))) {
      throw "Invalid ruled core cutting definition";
    }
  }

  public static function kind(cb:MoldBox, b:MoldBox):CoreSupportKind {
    final bottom = Math.abs(cb.z - b.z) < 1e-7;
    final top = Math.abs(cb.z + cb.height - b.z - b.height) < 1e-7;
    if (bottom) return RoutedSocket;
    if (!top) throw "Bridge requires a cavity opening onto the fill face";
    return Bridge;
  }

  /** The existing routed-foot construction in the receiving panel's frame.
   * +Z points into the cavity; the panel material is below Z0 in this frame.
   */
  public static function socketFrame(panel:PanelPlacement):materia.assembly.AssemblyRecord.AssemblyFrame {
    return switch panel.panel.contactFace {
      case materia.tooling.ToolingEnums.ContactFace.PositiveZ:
        F.compose(panel.pose, F.translation(0, 0, panel.panel.stock.measuredThickness));
      case materia.tooling.ToolingEnums.ContactFace.NegativeZ:
        F.compose(panel.pose, F.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, -1, 0, 0, 0, -1]));
      default:
        throw "Routed core socket needs a panel contact face: " + panel.panel.id;
    };
  }

  static function movedBox(value:MoldBox,
      pose:materia.assembly.AssemblyRecord.AssemblyFrame):MoldBox return CastingMoldPlanner.box(value.width,
    value.depth,
    value.height,
    F.compose(pose, F.translation(value.x + value.width / 2, value.y + value.depth / 2, value.z)));

  public static function routedSocket(cavity:MoldBox, featureId:String, r:ToolingRecipe, panel:PanelPlacement):{
    core:CastingMoldCore,
    penetration:PenetrationPlan
  } {
    final frame = socketFrame(panel), local = movedBox(cavity, F.inverse(frame));
    if (Math.abs(local.z) > 1e-7) throw "EPS pocket does not open on receiver panel: " + featureId;
    final bounds = materia.casting.CastingProfileGeometry.bounds(PanelContours.outside(panel.panel));
    final positive = panel.panel.contactFace == materia.tooling.ToolingEnums.ContactFace.PositiveZ;
    final virtualPanel = PanelJoints.blank(panel.panel.id,
      bounds.width,
      bounds.height,
      r.panel,
      r.routerDiameter,
      r.minimumLigament);
    final virtualBed:PanelPlacement = {
      panel: virtualPanel,
      pose: F.translation(bounds.x, positive ? bounds.y : -bounds.y - bounds.height, -r.panel.measuredThickness),
      withdrawal: {x: 0, y: 0, z: -1}
    };
    var core = MoldCoreLayers.box(local, featureId, r, RoutedSocket), records:Array<PenetrationPlan> = [];
    core = build(core, local, r, virtualBed, [], records);
    if (records.length != 1) throw "Routed socket needs one sealed receiver: " + featureId;
    final transform = F.compose(F.inverse(panel.pose), F.compose(frame, virtualBed.pose));
    final ux = F.transformVector(transform, 1, 0, 0), uy = F.transformVector(transform, 0, 1, 0);
    final sign = ux.x * uy.y - ux.y * uy.x;
    for (operation in virtualPanel.operations) {
      if (operation.id == core.support.socketOperationId) {
        var contour = [for (segment in operation.contour) {
          final a = F.transformPoint(transform, segment.start.x, segment.start.y, 0);
          final b = F.transformPoint(transform, segment.end.x, segment.end.y, 0), center = segment.center;
          final c = center == null ? null : F.transformPoint(transform, center.x, center.y, 0);
          {
            kind: segment.kind, start: {x: a.x, y: a.y}, end: {x: b.x, y: b.y}, center: c == null ? null : {
              x: c.x,
              y: c.y
            }, sweep: sign * segment.sweep
          };
        }];
        if (sign < 0) {
          contour.reverse();
          contour = [for (segment in contour) {
            kind: segment.kind, start: segment.end, end: segment.start, center: segment.center, sweep: -segment.sweep
          }];
        }
        panel.panel.operations.push(PanelJoints.operation(operation.id,
          operation.kind,
          contour,
          operation.depth,
          operation.toolDiameter, {
            side: positive ? MachiningSide.PositiveZ : MachiningSide.NegativeZ,
            through: operation.through,
            relief: operation.reliefToolDiameter
          }));
        panel.panel.contactOpenings.push(operation.id);
      }
    }
    PanelCodec.copy(panel.panel);
    final foot = core.support.foot;
    if (foot == null) throw "Routed socket is missing its EPS foot: " + featureId;
    final baseSupport = core.support;
    final movedFoot:materia.tooling.casting.CoreSupport.CoreFoot = {
      foam: movedBox(foot.foam, frame),
      cutting: {
        solid: foot.cutting.solid,
        block: foot.cutting.block,
        stockToMold: F.compose(frame, foot.cutting.stockToMold),
        wireDirection: foot.cutting.wireDirection,
        entryFace: foot.cutting.entryFace,
        exitFace: foot.cutting.exitFace
      }
    };
    final movedCore:CastingMoldCore = {
      id: core.id,
      featureId: core.featureId,
      cavity: MoldRegions.moved(core.cavity, frame),
      foamEnvelope: MoldRegions.moved(core.foamEnvelope, frame),
      layers: [for (layer in core.layers) {
        solid: layer.solid,
        block: layer.block,
        stockToMold: F.compose(frame, layer.stockToMold),
        wireDirection: layer.wireDirection,
        entryFace: layer.entryFace,
        exitFace: layer.exitFace
      }],
      coveringThickness: core.coveringThickness,
      support: {
        kind: baseSupport.kind,
        assemblyByLayer: baseSupport.assemblyByLayer,
        breakoutAfterLift: baseSupport.breakoutAfterLift,
        adhesiveSpec: baseSupport.adhesiveSpec,
        adhesiveThickness: baseSupport.adhesiveThickness,
        fitClearance: baseSupport.fitClearance,
        embedDepth: baseSupport.embedDepth,
        bondAreaMm2: baseSupport.bondAreaMm2,
        bridgeBondAreaMm2: baseSupport.bridgeBondAreaMm2,
        clampBearingAreaMm2: baseSupport.clampBearingAreaMm2,
        socketOperationId: baseSupport.socketOperationId,
        registrationProfiles: baseSupport.registrationProfiles,
        foot: movedFoot,
        panelIds: [panel.panel.id],
        bondedPanelIds: baseSupport.bondedPanelIds,
        hardware: baseSupport.hardware,
        padClosure: baseSupport.padClosure
      }
    };
    final record = records[0], seal = record.sealingFace;
    if (seal == null) throw "Routed socket is missing its sealing face: " + featureId;
    final movedRecord:PenetrationPlan = {
      panelId: record.panelId,
      operationId: record.operationId,
      kind: record.kind,
      insertId: record.insertId,
      sourceHoleId: record.sourceHoleId,
      coreId: record.coreId,
      sealMargin: record.sealMargin,
      sealMaterial: record.sealMaterial,
      sealingFace: F.compose(frame, seal),
      plug: record.plug
    };
    return {core: movedCore, penetration: movedRecord};
  }

  /** The receiver is sized from a certified contact rectangle, independently of
   * the rest of a branched EPS core. Neither rectangle is a material surrogate.
   */
  static function withCoreSupport(c:CastingMoldCore, support:CoreSupport):CastingMoldCore return {
    id: c.id,
    featureId: c.featureId,
    cavity: c.cavity,
    foamEnvelope: c.foamEnvelope,
    layers: c.layers,
    coveringThickness: c.coveringThickness,
    support: support
  };

  static function withSupportFields(s:CoreSupport, embedDepth:Float, bondAreaMm2:Float, bridgeBondAreaMm2:Float,
      socketOperationId:Null<String>, foot:Null<CoreFoot>):CoreSupport return {
        kind: s.kind,
        assemblyByLayer: s.assemblyByLayer,
        breakoutAfterLift: s.breakoutAfterLift,
        adhesiveSpec: s.adhesiveSpec,
        adhesiveThickness: s.adhesiveThickness,
        fitClearance: s.fitClearance,
        embedDepth: embedDepth,
        bondAreaMm2: bondAreaMm2,
        bridgeBondAreaMm2: bridgeBondAreaMm2,
        clampBearingAreaMm2: s.clampBearingAreaMm2,
        socketOperationId: socketOperationId,
        registrationProfiles: s.registrationProfiles,
        foot: foot,
        panelIds: s.panelIds,
        bondedPanelIds: s.bondedPanelIds,
        hardware: s.hardware,
        padClosure: s.padClosure
      };

  public static function socketFoot(c:CastingMoldCore,
      contact:SocketFootContact,
      r:ToolingRecipe,
      bed:PanelPlacement,
      penetrations:Array<PenetrationPlan>):CastingMoldCore {
    final foam = contact.foam;
    final cavityContact = contact.cavityContact;
    final baseZ = contact.baseZ;
    final contactZ = contact.contactZ;
    final s = c.support;
    final t = r.panel.measuredThickness;
    final l = r.minimumLigament;
    final tool = r.routerDiameter;
    final g = r.adhesiveLineThickness;
    final hw = r.hardware;
    if (s.kind != RoutedSocket) throw "Locating foot requires a routed-socket support: " + c.id;
    if (contactZ < baseZ - 1e-7) throw "EPS contact lies below its socket receiver: " + c.id;
    PanelJoints.validateClearance(r.jointClearance,
      r.panel.thicknessVariation,
      r.jointLiningAllowance,
      r.jointMachiningAllowance);
    s.panelIds.splice(0, s.panelIds.length);
    s.panelIds.push(bed.panel.id);
    if ((r.panel.measuredThickness / 3) > t - l
      || (r.panel.measuredThickness / 3) <= 2 * g) {
      throw "Core socket leaves insufficient bed stock or glue space";
    }
    final inset = tool + l;
    final foot:MoldBox = {
      x: foam.x + inset,
      y: foam.y + inset,
      z: baseZ - (r.panel.measuredThickness / 3) + g,
      width: foam.width - 2 * inset,
      depth: foam.depth - 2 * inset,
      height: contactZ - baseZ + (r.panel.measuredThickness / 3) - 2 * g
    };
    if (foot.width <= tool || foot.depth <= tool) throw "Core too small for locating foot";
    final socketOperationId = materia.tooling.ToolingIds.derive("", c.id, "-socket");
    final updated = withCoreSupport(c,
      withSupportFields(s,
      r.panel.measuredThickness / 3,
      foot.width * foot.depth,
      s.bridgeBondAreaMm2,
      socketOperationId,
      {foam: foot, cutting: cutting(foot, r.coreWireAxis)}));
    final op = PanelJoints.operation(socketOperationId,
      Pocket,
      PanelContours.relievedRectangle(foot.x + foot.width / 2 - bed.pose.x,
      foot.y + foot.depth / 2 - bed.pose.y,
      foot.width + r.jointClearance,
      foot.depth + r.jointClearance,
      tool / 2),
      (r.panel.measuredThickness / 3),
      tool, {
        side: MachiningSide.PositiveZ,
        through: false,
        relief: tool
      });
    final bounds = materia.casting.CastingProfileGeometry.bounds(op.contour);
    final cb = cavityContact;
    if (bounds.x + bed.pose.x < cb.x + l
      || bounds.y + bed.pose.y < cb.y + l || bounds.x + bounds.width + bed.pose.x > cb.x + cb.width - l
      || bounds.y + bounds.height + bed.pose.y > cb.y + cb.depth - l) {
      throw "Core socket escapes sealing footprint";
    }
    bed.panel.operations.push(op);
    bed.panel.contactOpenings.push(op.id);
    penetrations.push({
      panelId: bed.panel.id,
      operationId: op.id,
      kind: CoreSealed,
      insertId: null,
      coreId: c.id,
      sealMargin: l,
      sealMaterial: hw.sealMaterial,
      sealingFace: F.translation(cb.x + cb.width / 2, cb.y + cb.depth / 2, baseZ),
      plug: null
    });
    return updated;
  }

  public static function build(c:CastingMoldCore,
      b:MoldBox,
      r:ToolingRecipe,
      bed:PanelPlacement,
      panels:Array<PanelPlacement>,
      penetrations:Array<PenetrationPlan>):CastingMoldCore {
    final foam = MoldCores.singleBox(c.foamEnvelope, c.id);
    final cavity = MoldCores.singleBox(c.cavity, c.id);
    final s = c.support;
    final t = r.panel.measuredThickness;
    final l = r.minimumLigament;
    final tool = r.routerDiameter;
    final hw = r.hardware;
    PanelJoints.validateClearance(r.jointClearance,
      r.panel.thicknessVariation,
      r.jointLiningAllowance,
      r.jointMachiningAllowance);
    if (s.kind == RoutedSocket) {
      return socketFoot(c,
        {
          foam: {x: foam.x, y: foam.y, width: foam.width, depth: foam.depth},
          cavityContact: {x: cavity.x, y: cavity.y, width: cavity.width, depth: cavity.depth},
          baseZ: b.z,
          contactZ: b.z
        },
        r,
        bed,
        penetrations);
    }
    // The carrier is bonded to the foam; the bridge is bonded to the carrier.
    // Removable top pads register over the entire wall top in blind sockets.
    // Their locating pins and separate bolts sit outside the casting boundary.
    final edge = 2 * l + tool;
    final padDepth = hw.padDepth;
    final padWidth = b.width + 2 * t + 2 * edge;
    final px = b.x - t - edge;
    final cx = foam.x + foam.width / 2;
    final bw = Math.max(foam.width, hw.minimumBridgeWidth);
    final bridgeX = cx - bw / 2;
    final southY = b.y - padDepth - edge;
    final northY = b.y + b.depth;
    final bridgeY = southY;
    final bridgeDepth = b.depth + 2 * (padDepth + edge);
    final carrier = PanelJoints.blank(materia.tooling.ToolingIds.derive("", c.id, "-carrier"),
      foam.width,
      foam.depth,
      r.panel,
      tool,
      l);
    final bridge = PanelJoints.blank(materia.tooling.ToolingIds.derive("", c.id, "-bridge"),
      bw,
      bridgeDepth,
      r.panel,
      tool,
      l);
    function placed(p:PanelPlan, x:Float, y:Float, z:Float):Void {
      panels.push({panel: PanelCodec.copy(p), pose: F.translation(x, y, z), withdrawal: {x: 0, y: 0, z: 1}});
      s.panelIds.push(p.id);
    }
    for (north in [false, true]) {
      final id = materia.tooling.ToolingIds.derive("",
        c.id, north ? "-north-pad" : "-south-pad");
      final py = north ? northY : southY;
      final basePad = PanelJoints.blank(id, padWidth, padDepth + edge, r.panel, tool, l);
      final slotY = north ? t / 2 : padDepth + edge - t / 2;
      final pad = withPanelLabels(basePad,
        basePad.contactFace,
        basePad.labelX,
        north ? padDepth + edge - hw.labelOffset : hw.labelOffset);
      pad.operations.push(PanelJoints.operation("wall-top-socket",
        Rebate,
        PanelContours.relievedRectangle(padWidth / 2,
        slotY,
        b.width + 2 * t + r.jointClearance,
        t + r.jointClearance,
        tool / 2),
        t / 2,
        tool, {
          side: MachiningSide.NegativeZ,
          through: false,
          relief: tool
        }));
      final y = north ? b.y + b.depth + 2 * t : b.y - 2 * t;
      final pinx = cx - bw / 4;
      final boltx = cx + bw / 4;
      registration({
        receiver: pad,
        bridge: bridge,
        receiverOrigin: {x: px, y: py},
        bridgeOrigin: {x: bridgeX, y: bridgeY},
        pin: {x: pinx, y: y},
        bolt: {x: boltx, y: y},
        secondary: north,
        angle: Math.PI / 2,
        receiverPinId: "locating-pin",
        bridgePinId: north ? "secondary-slot" : "primary-pin",
        receiverBoltId: "clamp-bolt",
        bridgeBoltId: north ? "north-bolt" : "south-bolt"
      },
        r,
        r.jointClearance);
      final prefix = materia.tooling.ToolingIds.derive("", c.id, north ? "-north" : "-south");
      supportHardware(s.hardware,
        {
          pinId: materia.tooling.ToolingIds.derive("", prefix, "-pin"),
          boltId: materia.tooling.ToolingIds.derive("", prefix, "-bolt"),
          pin: {x: pinx, y: y},
          bolt: {x: boltx, y: y},
          z: b.z + b.height,
          attachments: [pad.id, bridge.id]
        },
        r);
      placed(pad, px, py, b.z + b.height);
    }
    placed(carrier, foam.x, foam.y, b.z + b.height);
    placed(bridge, bridgeX, bridgeY, b.z + b.height + t);
    s.bondedPanelIds.splice(0, s.bondedPanelIds.length);
    s.bondedPanelIds.push(carrier.id);
    s.bondedPanelIds.push(bridge.id);
    final bondArea = foam.width * foam.depth;
    return withCoreSupport(c,
      withSupportFields(s, s.embedDepth, bondArea, bondArea, s.socketOperationId, s.foot));
  }

  public static function validateFoot(c:CastingMoldCore, r:ToolingRecipe, bed:MoldBox):Void {
    final foam = MoldCores.singleBox(c.foamEnvelope, c.id);
    final s = c.support;
    final foot = s.foot;
    if (Math.abs(s.fitClearance - r.jointClearance) > 1e-7
      || Math.abs(s.adhesiveThickness - r.adhesiveLineThickness) > 1e-7) {
      throw "Core support differs from recipe";
    }
    if (s.kind != CoreSupportKind.RoutedSocket) return;
    if (foot == null) throw "Missing locating foot";
    if (Math.abs(s.embedDepth - r.panel.measuredThickness / 3) > 1e-7) throw "Locating foot does not match support";
    final f = foot.foam;
    final b = foot.cutting.block;
    final p = foot.cutting.stockToMold;
    for (n in [
      f.x,
      f.y,
      f.z,
      f.width,
      f.depth,
      f.height,
      b.x,
      b.y,
      b.z,
      b.width,
      b.depth,
      b.height,
      p.x,
      p.y,
      p.z,
      p.qx,
      p.qy,
      p.qz,
      p.qw
    ]) {
      if (!Math.isFinite(n)) throw "Invalid foot geometry";
    }
    validateCutting(foot.cutting, f, r);
    final inset = r.routerDiameter + r.minimumLigament;
    if (f.width <= 0 || f.depth <= 0 || f.height <= 0 || f.width > r.core.width || f.depth > r.core.depth
      || f.height > r.core.height || Math.abs(f.x - foam.x - inset) + Math.abs(f.y - foam.y - inset)
      + Math.abs(f.width - foam.width + 2 * inset) + Math.abs(f.depth - foam.depth + 2 * inset) + Math.abs(f.z - bed.z
      + (r.panel.measuredThickness / 3) - r.adhesiveLineThickness) + Math.abs(f.height - (r.panel.measuredThickness
      / 3) + 2 * r.adhesiveLineThickness) > 1e-7) {
      throw "Locating foot does not match support";
    }
    if (b.x != 0 || b.y != 0
      || b.z != 0 || Math.abs(b.width - f.width) + Math.abs(b.depth - f.depth) + Math.abs(b.height - f.height) > 1e-7
      || Math.abs(p.x - f.x) + Math.abs(p.y - f.y) + Math.abs(p.z - f.z) + Math.abs(p.qx) + Math.abs(p.qy)
      + Math.abs(p.qz) > 1e-7 || Math.abs(Math.abs(p.qw) - 1) > 1e-8) {
      throw "Invalid foot cutting definition";
    }
  }

  /** Dry cross-carrier, supported on faced board pads over the wall tops.
   * Pads use the existing former stock/machining route; external end clamps
   * and board capacity retain the existing closure qualification requirement.
   */
  public static function insertCarrier(p:CastingMoldPlan,
      insertId:String,
      face:materia.assembly.AssemblyRecord.AssemblyFrame,
      footprint:MoldBox):PanelPlacement {
    final b = p.cavity;
    final r = p.document.recipe;
    final t = r.panel.measuredThickness;
    final l = r.minimumLigament;
    if (face.z - p.document.setup.fillHeightMm
      < l - 1e-7) {
      throw "Insert carrier has insufficient dry clearance above fill: " + insertId;
    }
    final width = Math.max(r.hardware.minimumBridgeWidth, footprint.depth + 2 * l);
    if (width > b.depth) throw "Insert carrier exceeds the mold span: " + insertId;
    final y = Math.max(b.y, Math.min(b.y + b.depth - width, face.y - width / 2));
    if (footprint.y < y - 1e-7 || footprint.y + footprint.depth
      > y + width + 1e-7) {
      throw "Insert carrier cannot cover the mounting face: " + insertId;
    }
    final id = materia.tooling.ToolingIds.derive("fixture-carrier-", insertId);
    var left = b.x - t;
    var right = b.x + b.width + t;
    final center = b.x + b.width / 2;
    if (footprint.x > center + l) left = footprint.x - l;
    else if (footprint.x + footprint.width < center - l) right = footprint.x + footprint.width + l;
    final basePanel = PanelJoints.blank(id, right - left, width, r.panel, r.routerDiameter, l);
    final panel = withPanelLabels(basePanel,
      materia.tooling.ToolingEnums.ContactFace.NegativeZ,
      left > b.x ? right - left - 2 * r.hardware.labelOffset : 2 * r.hardware.labelOffset,
      width / 2);
    final placed:PanelPlacement = {panel: panel, pose: F.translation(left, y, face.z), withdrawal: {x: 0, y: 0, z: 1}};
    final bridgeIds:Array<String> = [];
    for (core in p.cores) {
      if (core.support.kind
        == Bridge) {
        for (member in core.support.bondedPanelIds) {
          if (!bridgeIds.contains(member)) bridgeIds.push(member);
        }
      }
    }
    for (other in p.supportPanels) {
      if (bridgeIds.contains(other.panel.id)) {
        final relative = F.compose(F.inverse(placed.pose), other.pose);
        final normal = F.transformVector(relative, 0, 0, 1);
        if (Math.abs(normal.z - 1) > 1e-8) throw "Dry carrier requires a parallel core support: " + other.panel.id;
        if (relative.z >= t - 1e-7 || relative.z + other.panel.stock.measuredThickness <= 1e-7) continue;
        final outline = PanelContours.outside(other.panel);
        final u = F.transformVector(relative, 1, 0, 0);
        final bounds = materia.casting.CastingProfileGeometry.bounds(PanelContours.placed(outline,
          Math.atan2(u.y, u.x),
          relative.x,
          relative.y));
        final x0 = Math.max(0, bounds.x);
        final x1 = Math.min(right - left, bounds.x + bounds.width);
        final y0 = Math.max(0, bounds.y);
        final y1 = Math.min(width, bounds.y + bounds.height);
        if (x1 - x0 <= 1e-7 || y1 - y0 <= 1e-7) continue;
        if (outline.length != 4 || outline.any(edge -> edge.center != null
          || (Math.abs(edge.start.x - edge.end.x) > 1e-7 && Math.abs(edge.start.y - edge.end.y)
          > 1e-7))) {
          throw "Dry carrier needs the exact non-rectangular support intersection: " + other.panel.id;
        }
        if (relative.z <= r.jointClearance) {
          throw "Core support crosses the source insert contact plane: "
            + insertId + "/" + other.panel.id;
        }
        final clearance = r.jointClearance;
        final cutWidth = x1 - x0 + clearance;
        final cutHeight = y1 - y0 + clearance;
        final open = x0 <= 1e-7 || y0 <= 1e-7 || x1 >= right - left - 1e-7 || y1 >= width - 1e-7;
        final contour = PanelContours.relievedRectangle((x0 + x1) / 2,
          (y0 + y1) / 2,
          cutWidth,
          cutHeight,
          r.routerDiameter / 2);
        panel.operations.push(PanelJoints.operation(materia.tooling.ToolingIds.derive("clear-", other.panel.id),
          open ? Rebate : Pocket,
          contour,
          t - relative.z + clearance,
          r.routerDiameter, {
            side: MachiningSide.PositiveZ,
            through: false,
            relief: r.routerDiameter
          }));
      }
    }
    for (wall in p.panels.members.filter(member -> member.panel.id == "east" || member.panel.id == "west")) {
      if ((wall.panel.id == "east"
        && right < b.x + b.width + t - 1e-7) || (wall.panel.id == "west" && left > b.x - t + 1e-7)) {
        continue;
      }
      final outline = materia.casting.CastingProfileGeometry.bounds(PanelContours.outside(wall.panel));
      final top = F.transformPoint(wall.pose, 0, outline.y + outline.height, 0).z;
      final gap = face.z - top;
      if (gap < -1e-7) throw "Insert carrier intersects wall top: " + insertId + "/" + wall.panel.id;
      if (gap > 1e-7) {
        final padId = materia.tooling.ToolingIds.derive("", id, "-" + wall.panel.id + "-pad");
        p.formers.push({
          volume: {
            id: padId,
            material: FormerStock,
            cuts: [],
            regions: [],
            profiles: [],
            pieces: [{
              x: wall.panel.id == "east" ? b.x + b.width : b.x - t,
              y: y,
              z: top,
              width: t,
              depth: width,
              height: gap
            }]
          },
          featureIds: [],
          withdrawal: {x: 0, y: 0, z: 1},
          draftDegrees: 0
        });
      }
    }
    p.supportPanels.push({
      panel: PanelCodec.copy(placed.panel),
      pose: placed.pose,
      withdrawal: placed.withdrawal
    });
    return placed;
  }

  public static function sharedBridges(b:MoldBox,
      r:ToolingRecipe,
      cores:Array<CastingMoldCore>,
      panels:Array<PanelPlacement>,
      hardware:Array<SupportHardware>,
      raised:MoldPanels.RaisedWalls = MoldPanels.RaisedWalls.EastWest):Void {
    final allCores = cores;
    cores = allCores.filter(core -> core.support.kind == Bridge);
    function seatBounds(core:CastingMoldCore):MoldBox {
      final rows = MoldCores.section(core.foamEnvelope, b.z + b.height - core.support.adhesiveThickness, core.id);
      final outers = rows.filter(row -> row.depth == 0);
      if (outers.length != 1) throw "Bridge needs one connected EPS contact: " + core.id;
      final footprint = materia.casting.CastingProfileGeometry.bounds(outers[0].contour);
      final cover = core.coveringThickness;
      return {
        x: footprint.x - cover,
        y: footprint.y - cover,
        z: b.z + b.height,
        width: footprint.width + 2 * cover,
        depth: footprint.height + 2 * cover,
        height: r.panel.measuredThickness
      };
    }
    if (cores.length == 0) return;
    if (raised == MoldPanels.RaisedWalls.NorthSouth) {
      // Reuse one bridge construction in a rotated frame: the rails
      // always seat on the raised pair of walls, including their ends.
      final frame = F.fromRotationMatrix(0, 0, 0, [0, -1, 0, 1, 0, 0, 0, 0, 1]);
      final inverse = F.inverse(frame);
      final localBox:CastingMoldPlan.MoldBox = {
        x: b.y,
        y: -b.x - b.width,
        z: b.z,
        width: b.depth,
        depth: b.width,
        height: b.height
      };
      final localCores:Array<CastingMoldCore> = [for (core in cores) {
        id: core.id,
        featureId: core.featureId, cavity: MoldRegions.moved(core.cavity, inverse),
        foamEnvelope: MoldRegions.moved(core.foamEnvelope,
          inverse),
        layers: [for (layer in core.layers) {
          solid: layer.solid, block: layer.block, stockToMold: F.compose(inverse,
            layer.stockToMold), wireDirection: layer.wireDirection, entryFace: layer.entryFace, exitFace: layer.exitFace
        }], coveringThickness: core.coveringThickness, support: core.support
      }];
      final localPanels:Array<PanelPlacement> = [];
      final localHardware:Array<SupportHardware> = [];
      sharedBridges(localBox, r, localCores, localPanels, localHardware, MoldPanels.RaisedWalls.EastWest);
      for (i in 0...cores.length) {
        final updated = withCoreSupport(cores[i], localCores[i].support);
        cores[i] = updated;
        for (ai in 0...allCores.length) {
          if (allCores[ai].id == updated.id) allCores[ai] = updated;
        }
      }
      for (panel in localPanels) {
        for (opIndex in 0...panel.panel.operations.length) {
          final operation = panel.panel.operations[opIndex];
          if (operation.id == "wall-top-socket") {
            // North/south walls include both corner laps, unlike the
            // east/west walls. Their actual support span includes 2t.
            final edge = 2 * r.minimumLigament + r.routerDiameter;
            final pad = r.hardware.padDepth;
            final right = panel.panel.id == "bridge-right-rail";
            panel.panel.operations[opIndex] = {
              id: operation.id,
              kind: operation.kind,
              contour: PanelContours.relievedRectangle(right
                ? r.panel.measuredThickness / 2 : pad + edge - r.panel.measuredThickness / 2,
                (localBox.depth + 2 * r.panel.measuredThickness + 2 * edge) / 2,
                r.panel.measuredThickness + r.jointClearance,
                localBox.depth + 2 * r.panel.measuredThickness + r.jointClearance,
                r.routerDiameter / 2),
              side: operation.side,
              setupId: operation.setupId,
              depth: operation.depth,
              through: operation.through,
              toolDiameter: operation.toolDiameter,
              reliefToolDiameter: operation.reliefToolDiameter,
              accessVia: operation.accessVia
            };
          }
        }
        panels.push({
          panel: PanelCodec.copy(panel.panel),
          pose: F.compose(frame, panel.pose),
          withdrawal: F.transformVector(frame, panel.withdrawal.x, panel.withdrawal.y, panel.withdrawal.z)
        });
      }
      for (item in localHardware) {
        hardware.push({
          attachmentIds: item.attachmentIds,
          id: item.id,
          kind: item.kind,
          pose: F.compose(frame, item.pose),
          diameter: item.diameter,
          length: item.length
        });
      }
      return;
    }
    final t = r.panel.measuredThickness;
    final l = r.minimumLigament;
    final edge = 2 * l + r.routerDiameter;
    final pad = r.hardware.padDepth;
    // Overlapping beam bands are one physical row. A branched core is
    // supported at its actual pour-face contact, not its full-height bounds.
    var rows:Array<BridgeRow> = [];
    for (core in cores) {
      final bounds = seatBounds(core);
      final y = bounds.y + bounds.depth / 2;
      final width = Math.max(r.hardware.minimumBridgeWidth, bounds.depth / 2);
      if (!Math.isFinite(width)
        || width < r.hardware.minimumBridgeWidth) {
        throw "Core row cannot provide the minimum bridge width: " + core.id;
      }
      rows.push(BridgeRow(y - width / 2, y + width / 2, [core.id]));
    }
    rows.sort((left, right) -> left.bottom != right.bottom ? std.Comparison.compare(left.bottom,
      right.bottom) : std.Comparison.compare(left.top, right.top));
    final merged:Array<BridgeRow> = [];
    for (row in rows) {
      if (merged.length > 0 && row.bottom <= merged[merged.length - 1].top + 1e-7) {
        final previous = merged[merged.length - 1];
        previous.top = Math.max(previous.top, row.top);
        previous.memberIds = previous.memberIds.concat(row.memberIds);
      } else {
        merged.push(row);
      }
    }
    rows = merged;
    function place(panel:PanelPlan, x:Float, y:Float, z:Float):Void panels.push({
      panel: PanelCodec.copy(panel),
      pose: F.translation(x, y, z),
      withdrawal: {x: 0, y: 0, z: 1}
    });
    final rails = [];
    for (right in [false, true]) {
      final x = right ? b.x + b.width : b.x - pad - edge;
      final y = b.y - t - edge;
      final baseRail = PanelJoints.blank(right ? "bridge-right-rail" : "bridge-left-rail",
        pad + edge,
        b.depth + 2 * t + 2 * edge,
        r.panel,
        r.routerDiameter,
        l);
      final rail = withPanelLabels(baseRail,
        baseRail.contactFace,
        right ? pad + edge - 2 * r.hardware.labelOffset : 2 * r.hardware.labelOffset,
        baseRail.labelY);
      rail.operations.push(PanelJoints.operation("wall-top-socket",
        Rebate,
        PanelContours.relievedRectangle(right ? t / 2 : pad + edge - t / 2,
        (b.depth + 2 * t + 2 * edge) / 2,
        t + r.jointClearance,
        b.depth + r.jointClearance,
        r.routerDiameter / 2),
        t / 2,
        r.routerDiameter, {
          side: MachiningSide.NegativeZ,
          through: false,
          relief: r.routerDiameter
        }));
      rails.push({panel: rail, x: x, y: y, right: right});
    }
    for (index in 0...rows.length) {
      final row = rows[index];
      final y = (row.bottom + row.top) / 2;
      final width = row.top - row.bottom;
      if (width < r.hardware.minimumBridgeWidth - 1e-7) throw "Core row is below the minimum bridge width";
      final id = "core-bridge-" + index;
      final baseBeam = PanelJoints.blank(id,
        b.width + 2 * (pad + edge),
        width,
        r.panel,
        r.routerDiameter,
        l);
      final bx = b.x - pad - edge;
      final by = y - width / 2;
      final beam = withPanelLabels(baseBeam, baseBeam.contactFace, baseBeam.labelX, width / 2);
      for (rail in rails) {
        final x = rail.right ? b.x + b.width + 2 * t : b.x - 2 * t;
        final py = y - width / 4;
        final byy = y + width / 4;
        registration({
          receiver: rail.panel,
          bridge: beam,
          receiverOrigin: {x: rail.x, y: rail.y},
          bridgeOrigin: {x: bx, y: by},
          pin: {x: x, y: py},
          bolt: {x: x, y: byy},
          secondary: rail.right,
          angle: 0,
          receiverPinId: "pin-" + index,
          bridgePinId: rail.right ? "secondary-slot" : "primary-pin",
          receiverBoltId: "bolt-" + index,
          bridgeBoltId: rail.right ? "right-bolt" : "left-bolt"
        },
          r,
          r.jointClearance);
        supportHardware(hardware,
          {
            pinId: id + (rail.right ? "-right-pin" : "-left-pin"),
            boltId: id + (rail.right ? "-right-bolt" : "-left-bolt"),
            pin: {x: x, y: py},
            bolt: {x: x, y: byy},
            z: b.z + b.height,
            attachments: [rail.panel.id, beam.id]
          },
          r);
      }
      place(beam, bx, by, b.z + b.height + t);
      for (ci in 0...cores.length) {
        final c = cores[ci];
        if (row.memberIds.contains(c.id)) {
          c.support.bondedPanelIds.splice(0, c.support.bondedPanelIds.length);
          c.support.bondedPanelIds.push(MoldCores.carrierId(c));
          c.support.bondedPanelIds.push(id);
          final foam = MoldCores.foam(c);
          final f = MoldCores.stockBounds(c.foamEnvelope, c.id);
          final contactZ = b.z + b.height - c.support.adhesiveThickness;
          final bondArea = MoldCores.area(MoldCores.section(foam, contactZ, c.id));
          // Intersect the actual foam with the beam band, then measure its
          // exact contact section; a curved pad never gets its blank's area.
          final band = MoldRegions.box({x: f.x, y: by, z: f.z, width: f.width, depth: width, height: f.height});
          final bridgeBondArea = MoldCores.area(MoldCores.section(materia.casting.CastingRegion.Intersection([
            foam,
            band
          ]),
            contactZ,
            c.id));
          final updated = withCoreSupport(c,
            withSupportFields(c.support,
            c.support.embedDepth,
            bondArea,
            bridgeBondArea,
            c.support.socketOperationId,
            c.support.foot));
          cores[ci] = updated;
          for (ai in 0...allCores.length) {
            if (allCores[ai].id == updated.id) allCores[ai] = updated;
          }
          panels.push(MoldCores.carrier(updated, r, b.z + b.height));
        }
      }
    }
    for (rail in rails) place(rail.panel, rail.x, rail.y, b.z + b.height);
  }

  static function registration(s:BridgeRegistration, r:ToolingRecipe, clearance:Float):Void {
    final h = r.hardware;
    final d = h.locatingPinDiameter + clearance;
    final t = r.panel.measuredThickness;
    final pinX = s.pin.x - s.receiverOrigin.x;
    final pinY = s.pin.y - s.receiverOrigin.y;
    s.receiver.operations.push(PanelJoints.operation(s.receiverPinId,
      Drill,
      PanelContours.circle(pinX, pinY, d / 2),
      t,
      d));
    s.receiver.operations.push(PanelJoints.operation(s.receiverBoltId,
      Drill,
      PanelContours.circle(s.bolt.x - s.receiverOrigin.x,
      s.bolt.y - s.receiverOrigin.y, h.supportClearanceDiameter / 2),
      t,
      h.supportClearanceDiameter));
    final x = s.pin.x - s.bridgeOrigin.x;
    final y = s.pin.y - s.bridgeOrigin.y;
    final contour = s.secondary ? PanelContours.placed(PanelContours.obround(0, 0, d + h.secondaryPinTravel, d),
      s.angle,
      x,
      y) : PanelContours.circle(x,
      y,
      d / 2);
    s.bridge.operations.push(PanelJoints.operation(s.bridgePinId,
      s.secondary ? InsideProfile : Drill,
      contour,
      t,
      s.secondary ? r.routerDiameter : d));
    s.bridge.operations.push(PanelJoints.operation(s.bridgeBoltId,
      Drill,
      PanelContours.circle(s.bolt.x - s.bridgeOrigin.x, s.bolt.y - s.bridgeOrigin.y, h.supportClearanceDiameter / 2),
      t,
      h.supportClearanceDiameter));
  }

  static function supportHardware(out:Array<SupportHardware>,
      spec:SupportHardwareSpec,
      r:ToolingRecipe):Void {
    final t = r.panel.measuredThickness;
    out.push({
      id: spec.pinId,
      kind: LocatingPin,
      attachmentIds: spec.attachments.copy(),
      pose: F.translation(spec.pin.x, spec.pin.y, spec.z),
      diameter: r.hardware.locatingPinDiameter,
      length: 2 * t
    });
    out.push({
      id: spec.boltId,
      kind: ClampBolt,
      attachmentIds: spec.attachments.copy(),
      pose: F.translation(spec.bolt.x, spec.bolt.y, spec.z + 2 * t),
      diameter: r.hardware.supportScrewDiameter,
      length: 2 * t
    });
  }

  static function withPanelLabels(panel:PanelPlan,
      contactFace:materia.tooling.ToolingEnums.ContactFace,
      labelX:Float,
      labelY:Float):PanelPlan return {
        id: panel.id,
        revision: panel.revision,
        stock: panel.stock,
        operations: panel.operations,
        minimumLigament: panel.minimumLigament,
        contactFace: contactFace,
        contactOpenings: panel.contactOpenings,
        labelSide: panel.labelSide,
        labelX: labelX,
        labelY: labelY
      };
}

private class BridgeRow {

  public function new(public var bottom:Float, public var top:Float, public var memberIds:Array<String>) {}
}
