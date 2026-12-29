package materia.cabinetry;

import materia.bim.core.ServiceBox;
import materia.bim.core.ServiceFrame;
import materia.cabinetry.CabinetUnits.MillworkKind;
import materia.cabinetry.CabinetUnits.MillworkUnit;

/** Severity level of a cabinetry-vs-MEP coordination finding. */
enum MepIssueSeverity implements Equatable {
  Error;
  Warning;
}

/** Category of an MEP point service checked against kitchen millwork. */
enum MepServiceKind implements Equatable {
  ElectricalSocket;
  ElectricalBoard;
  TelecomBox;
  ColdWater;
  HotWater;
  Drain;
  Gas;
  ExtractionHood;
}

/** One MEP point service (water, drain, gas, electrical socket, or hood extraction) in model millimetres. */
struct MepServicePoint {
  public final id:String;
  public final label:String;
  public final kind:MepServiceKind;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final radiusMm:Float = 25.0;
}

/** One millwork unit positioned in model coordinates (millimetres). */
struct PlacedMillworkUnit {
  public final unit:MillworkUnit;
  public final x:Float;
  public final y:Float;
  public final z:Float;
  /** False when the cabinet run runs along X (depth along Y); true when run runs along Y (depth along X). */
  public final alongY:Bool = false;
  /** True when the rear wall lies at the maximum depth edge (north or east wall) instead of minimum (south or west). */
  public final backAtMax:Bool = false;
}

/** Clearance rules for cabinetry-vs-MEP coordination checks (millimetres). */
struct MepAuditConfig {
  /** Minimum clearance from each face of a vertical cabinet gable panel for plumbing/drain/gas penetrations. */
  public final gableClearanceMm:Float = 25.0;
  /** Minimum vertical clear height from countertop top surface to underside of wall cabinets. */
  public final minWallClearanceMm:Float = 450.0;
  /** Minimum vertical clear height from countertop/hob surface to underside of wall cabinets above a hob. */
  public final minHobClearanceMm:Float = 650.0;
  /** Horizontal expansion on each side of a hob zone for overhead clearance checks. */
  public final hobHorizontalMarginMm:Float = 0.0;
  /** Tolerance behind a cabinet back face to capture wall-recessed or wall-surface MEP fixtures. */
  public final wallSurfaceToleranceMm:Float = 100.0;
}

/** Structured cabinetry-vs-MEP coordination issue. */
struct CabinetMepIssue implements Equatable {
  public final severity:MepIssueSeverity;
  public final code:String;
  public final unitId:String;
  public final serviceId:String;
  public final message:String;
}

/** Input bundle for `CabinetMepAudit.audit`. */
struct MepAuditInput {
  public final units:Array<PlacedMillworkUnit>;
  public final serviceBoxes:Array<ServiceBox>;
  public final serviceFrames:Array<ServiceFrame>;
  public final servicePoints:Array<MepServicePoint>;
  public final config:MepAuditConfig;
}

private struct Box3 {
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final minZ:Float;
  public final maxZ:Float;
}

private struct HobZone {
  public final id:String;
  public final alongY:Bool;
  public final minAlong:Float;
  public final maxAlong:Float;
  public final worktopTopZ:Float;
}

/** Pure-data coordination audit checking placed cabinetry runs against BIM ServiceBoxes, ServiceFrames, and MEP points. */
class CabinetMepAudit {
  public static inline final CODE_SERVICE_BEHIND_TALL = "mep.service_behind_tall_unit";
  public static inline final CODE_SERVICE_BELOW_WORKTOP = "mep.service_below_worktop";
  public static inline final CODE_PLUMBING_HITS_GABLE = "mep.plumbing_hits_gable";
  public static inline final CODE_PLUMBING_OUTSIDE_SINK = "mep.plumbing_outside_sink_cavity";
  public static inline final CODE_SERVICE_FRAME_COLLISION = "mep.cabinet_collides_service_frame";
  public static inline final CODE_WALL_OVERLAPS_SERVICE = "mep.wall_cabinet_overlaps_service";
  public static inline final CODE_WALL_CLEARANCE_WORKTOP = "mep.wall_clearance_above_worktop";
  public static inline final CODE_WALL_CLEARANCE_HOB = "mep.wall_clearance_above_hob";

  /** Audit a placed cabinetry layout against ServiceBoxes, ServiceFrames, and MEP service points. */
  public static function audit(input:MepAuditInput):Array<CabinetMepIssue> {
    final issues:Array<CabinetMepIssue> = [];
    final cfg = input.config;

    auditServiceBoxes(issues, input.units, input.serviceBoxes, cfg);
    auditServiceFrames(issues, input.units, input.serviceFrames);
    auditServicePoints(issues, input.units, input.servicePoints, cfg);
    auditWallClearances(issues, input.units, cfg);

    return issues;
  }

  static function auditServiceBoxes(issues:Array<CabinetMepIssue>, units:Array<PlacedMillworkUnit>,
      boxes:Array<ServiceBox>, cfg:MepAuditConfig):Void {
    for (box in boxes) {
      final svcBox = Box3(box.x, box.x + box.width, box.y, box.y + box.depth, box.z, box.z + box.height);
      final kindLabel = box.spaces == 0 ? "Telecom box" : "Electrical service box";
      for (placed in units) {
        final uBox = expandedWallBox(placed, cfg.wallSurfaceToleranceMm);
        if (!boxesOverlap(svcBox, uBox)) continue;
        switch placed.unit.kind {
          case TallAppliance | TallPantry:
            pushUnique(issues, CabinetMepIssue(Error, CODE_SERVICE_BEHIND_TALL, placed.unit.id, box.id,
              '$kindLabel "${box.id}" is trapped behind tall unit "${placed.unit.id}"'));
          case Base | SinkBase | HobBase | DrawerBase | Countertop:
            pushUnique(issues, CabinetMepIssue(Error, CODE_SERVICE_BELOW_WORKTOP, placed.unit.id, box.id,
              '$kindLabel "${box.id}" is trapped below worktop behind "${placed.unit.id}"'));
          case Wall:
            pushUnique(issues, CabinetMepIssue(Error, CODE_WALL_OVERLAPS_SERVICE, placed.unit.id, box.id,
              'Wall cabinet "${placed.unit.id}" overlaps $kindLabel "${box.id}"'));
        }
      }
    }
  }

  static function auditServiceFrames(issues:Array<CabinetMepIssue>, units:Array<PlacedMillworkUnit>,
      frames:Array<ServiceFrame>):Void {
    for (frame in frames) {
      final frameBox = Box3(frame.x, frame.x + frame.width, frame.y, frame.y + frame.depth, frame.elevation,
        frame.elevation + frame.height);
      for (placed in units) {
        final uBox = unitBox(placed);
        if (boxesOverlapStrict(frameBox, uBox)) {
          pushUnique(issues, CabinetMepIssue(Error, CODE_SERVICE_FRAME_COLLISION, placed.unit.id, frame.id,
            'Millwork unit "${placed.unit.id}" collides with service frame "${frame.id}"'));
        }
      }
    }
  }

  static function auditServicePoints(issues:Array<CabinetMepIssue>, units:Array<PlacedMillworkUnit>,
      points:Array<MepServicePoint>, cfg:MepAuditConfig):Void {
    for (pt in points) {
      if (isElectricalOrTelecom(pt.kind)) {
        auditElectricalPoint(issues, units, pt, cfg);
      } else if (pt.kind == ExtractionHood) {
        auditExtractionPoint(issues, units, pt, cfg);
      } else {
        auditPlumbingPoint(issues, units, pt, cfg);
      }
    }
  }

  static function auditElectricalPoint(issues:Array<CabinetMepIssue>, units:Array<PlacedMillworkUnit>,
      pt:MepServicePoint, cfg:MepAuditConfig):Void {
    final ptBox = pointBox(pt);
    for (placed in units) {
      final uBox = expandedWallBox(placed, cfg.wallSurfaceToleranceMm);
      if (!boxesOverlap(ptBox, uBox)) continue;
      switch placed.unit.kind {
        case TallAppliance | TallPantry:
          pushUnique(issues, CabinetMepIssue(Error, CODE_SERVICE_BEHIND_TALL, placed.unit.id, pt.id,
            'Electrical/telecom point "${pt.id}" is trapped behind tall unit "${placed.unit.id}"'));
        case Base | DrawerBase | Countertop:
          pushUnique(issues, CabinetMepIssue(Error, CODE_SERVICE_BELOW_WORKTOP, placed.unit.id, pt.id,
            'Electrical/telecom point "${pt.id}" is inaccessible below worktop behind "${placed.unit.id}"'));
        case SinkBase:
          if (pt.kind == ElectricalBoard || pt.kind == TelecomBox) {
            pushUnique(issues, CabinetMepIssue(Error, CODE_SERVICE_BELOW_WORKTOP, placed.unit.id, pt.id,
              'Electrical/telecom box "${pt.id}" cannot be located inside sink base "${placed.unit.id}"'));
          }
        case HobBase:
          if (pt.kind == ElectricalBoard || pt.kind == TelecomBox) {
            pushUnique(issues, CabinetMepIssue(Error, CODE_SERVICE_BELOW_WORKTOP, placed.unit.id, pt.id,
              'Electrical/telecom box "${pt.id}" cannot be located inside hob base "${placed.unit.id}"'));
          }
        case Wall:
          pushUnique(issues, CabinetMepIssue(Error, CODE_WALL_OVERLAPS_SERVICE, placed.unit.id, pt.id,
            'Wall cabinet "${placed.unit.id}" overlaps electrical/telecom point "${pt.id}"'));
      }
    }
  }

  static function auditExtractionPoint(issues:Array<CabinetMepIssue>, units:Array<PlacedMillworkUnit>,
      pt:MepServicePoint, cfg:MepAuditConfig):Void {
    final ptBox = pointBox(pt);
    for (placed in units) {
      if (placed.unit.kind != Wall) continue;
      final uBox = expandedWallBox(placed, cfg.wallSurfaceToleranceMm);
      if (boxesOverlap(ptBox, uBox)) {
        pushUnique(issues, CabinetMepIssue(Error, CODE_WALL_OVERLAPS_SERVICE, placed.unit.id, pt.id,
          'Wall cabinet "${placed.unit.id}" overlaps extraction zone "${pt.id}"'));
      }
    }
  }

  static function auditPlumbingPoint(issues:Array<CabinetMepIssue>, units:Array<PlacedMillworkUnit>,
      pt:MepServicePoint, cfg:MepAuditConfig):Void {
    var hitGable = false;
    var insideSinkCavity = false;
    var collidingNonSinkUnit:Null<String> = null;

    for (placed in units) {
      if (placed.unit.kind == Countertop || placed.unit.kind == Wall) continue;
      final uBox = expandedWallBox(placed, cfg.wallSurfaceToleranceMm);
      if (pt.z < uBox.minZ || pt.z > uBox.maxZ) continue;
      if (!depthOverlaps(placed, pt, cfg.wallSurfaceToleranceMm)) continue;

      final alongStart = placed.alongY ? placed.y : placed.x;
      final alongEnd = alongStart + placed.unit.widthMm;
      final ptAlong = placed.alongY ? pt.y : pt.x;
      final halfPanel = placed.unit.panelThicknessMm * 0.5;
      final exclusion = halfPanel + cfg.gableClearanceMm;
      final leftCenter = alongStart + halfPanel;
      final rightCenter = alongEnd - halfPanel;

      if (Math.abs(ptAlong - leftCenter) <= exclusion || Math.abs(ptAlong - rightCenter) <= exclusion) {
        hitGable = true;
        pushUnique(issues, CabinetMepIssue(Error, CODE_PLUMBING_HITS_GABLE, placed.unit.id, pt.id,
          'Plumbing/drain point "${pt.id}" collides with vertical gable of "${placed.unit.id}"'));
        continue;
      }

      if (ptAlong > leftCenter + exclusion && ptAlong < rightCenter - exclusion) {
        if (placed.unit.kind == SinkBase) {
          insideSinkCavity = true;
        } else if (pt.kind != Gas || placed.unit.kind != HobBase) {
          collidingNonSinkUnit = placed.unit.id;
        }
      }
    }

    if (!hitGable && !insideSinkCavity && collidingNonSinkUnit != null) {
      pushUnique(issues, CabinetMepIssue(Warning, CODE_PLUMBING_OUTSIDE_SINK, collidingNonSinkUnit, pt.id,
        'Plumbing/drain point "${pt.id}" falls behind "${collidingNonSinkUnit}" outside a sink-base cavity'));
    }
  }

  static function auditWallClearances(issues:Array<CabinetMepIssue>, units:Array<PlacedMillworkUnit>,
      cfg:MepAuditConfig):Void {
    final hobZones = collectHobZones(units);

    for (wall in units) {
      if (wall.unit.kind != Wall) continue;
      final wallAlongMin = wall.alongY ? wall.y : wall.x;
      final wallAlongMax = wallAlongMin + wall.unit.widthMm;
      final wallBottomZ = wall.z;

      // First check clearance over any hob zone overlapping this wall cabinet.
      var checkedHob = false;
      for (hob in hobZones) {
        if (hob.alongY != wall.alongY) continue;
        final hobMin = hob.minAlong - cfg.hobHorizontalMarginMm;
        final hobMax = hob.maxAlong + cfg.hobHorizontalMarginMm;
        if (wallAlongMax <= hobMin || wallAlongMin >= hobMax) continue;
        checkedHob = true;
        final clearance = CabinetModel.round3(wallBottomZ - hob.worktopTopZ);
        if (clearance < cfg.minHobClearanceMm) {
          pushUnique(issues, CabinetMepIssue(Error, CODE_WALL_CLEARANCE_HOB, wall.unit.id, hob.id,
            'Wall cabinet "${wall.unit.id}" clearance above hob "${hob.id}" is ${clearance} mm (minimum ${cfg.minHobClearanceMm} mm)'));
        }
      }

      if (checkedHob) continue;

      // Otherwise check clearance over overlapping countertops or counter-height base units.
      for (other in units) {
        if (other.alongY != wall.alongY) continue;
        if (other.unit.kind != Countertop && !isBaseUnit(other.unit.kind)) continue;
        final otherMin = other.alongY ? other.y : other.x;
        final otherMax = otherMin + other.unit.widthMm;
        if (wallAlongMax <= otherMin || wallAlongMin >= otherMax) continue;
        final worktopTopZ = other.z + other.unit.heightMm;
        final clearance = CabinetModel.round3(wallBottomZ - worktopTopZ);
        if (clearance < cfg.minWallClearanceMm) {
          pushUnique(issues, CabinetMepIssue(Error, CODE_WALL_CLEARANCE_WORKTOP, wall.unit.id, other.unit.id,
            'Wall cabinet "${wall.unit.id}" clearance above "${other.unit.id}" is ${clearance} mm (minimum ${cfg.minWallClearanceMm} mm)'));
        }
      }
    }
  }

  static function collectHobZones(units:Array<PlacedMillworkUnit>):Array<HobZone> {
    final zones:Array<HobZone> = [];
    for (placed in units) {
      if (placed.unit.kind == Countertop) {
        final topZ = placed.z + placed.unit.heightMm;
        final baseAlong = placed.alongY ? placed.y : placed.x;
        for (cutout in placed.unit.cutouts) {
          if (cutout.kind == "hob") {
            zones.push(HobZone(cutout.id, placed.alongY, baseAlong + cutout.offsetXMm,
              baseAlong + cutout.offsetXMm + cutout.widthMm, topZ));
          }
        }
      }
    }
    if (zones.length == 0) {
      for (placed in units) {
        if (placed.unit.kind == HobBase) {
          final baseAlong = placed.alongY ? placed.y : placed.x;
          zones.push(HobZone(placed.unit.id, placed.alongY, baseAlong, baseAlong + placed.unit.widthMm,
            placed.z + placed.unit.heightMm));
        }
      }
    }
    return zones;
  }

  static function isBaseUnit(kind:MillworkKind):Bool {
    return switch kind {
      case Base | SinkBase | HobBase | DrawerBase: true;
      default: false;
    };
  }

  static function isElectricalOrTelecom(kind:MepServiceKind):Bool {
    return switch kind {
      case ElectricalSocket | ElectricalBoard | TelecomBox: true;
      default: false;
    };
  }

  static function unitBox(placed:PlacedMillworkUnit):Box3 {
    final dx = placed.alongY ? placed.unit.depthMm : placed.unit.widthMm;
    final dy = placed.alongY ? placed.unit.widthMm : placed.unit.depthMm;
    return Box3(placed.x, placed.x + dx, placed.y, placed.y + dy, placed.z, placed.z + placed.unit.heightMm);
  }

  static function expandedWallBox(placed:PlacedMillworkUnit, wallToleranceMm:Float):Box3 {
    final b = unitBox(placed);
    if (placed.alongY) {
      if (placed.backAtMax) {
        return Box3(b.minX, b.maxX + wallToleranceMm, b.minY, b.maxY, b.minZ, b.maxZ);
      }
      return Box3(b.minX - wallToleranceMm, b.maxX, b.minY, b.maxY, b.minZ, b.maxZ);
    }
    if (placed.backAtMax) {
      return Box3(b.minX, b.maxX, b.minY, b.maxY + wallToleranceMm, b.minZ, b.maxZ);
    }
    return Box3(b.minX, b.maxX, b.minY - wallToleranceMm, b.maxY, b.minZ, b.maxZ);
  }

  static function depthOverlaps(placed:PlacedMillworkUnit, pt:MepServicePoint, wallToleranceMm:Float):Bool {
    final depthStart = placed.alongY ? placed.x : placed.y;
    final depthEnd = depthStart + placed.unit.depthMm;
    final ptDepth = placed.alongY ? pt.x : pt.y;
    if (placed.backAtMax) {
      return ptDepth >= depthStart - pt.radiusMm && ptDepth <= depthEnd + wallToleranceMm;
    }
    return ptDepth >= depthStart - wallToleranceMm && ptDepth <= depthEnd + pt.radiusMm;
  }

  static function pointBox(pt:MepServicePoint):Box3 {
    final r = Math.max(0.0, pt.radiusMm);
    return Box3(pt.x - r, pt.x + r, pt.y - r, pt.y + r, pt.z - r, pt.z + r);
  }

  static function boxesOverlap(a:Box3, b:Box3):Bool {
    return a.minX <= b.maxX && a.maxX >= b.minX && a.minY <= b.maxY && a.maxY >= b.minY && a.minZ <= b.maxZ
      && a.maxZ >= b.minZ;
  }

  static function boxesOverlapStrict(a:Box3, b:Box3):Bool {
    return a.minX < b.maxX && a.maxX > b.minX && a.minY < b.maxY && a.maxY > b.minY && a.minZ < b.maxZ
      && a.maxZ > b.minZ;
  }

  static function pushUnique(issues:Array<CabinetMepIssue>, issue:CabinetMepIssue):Void {
    for (existing in issues) {
      if (existing.code == issue.code && existing.unitId == issue.unitId && existing.serviceId == issue.serviceId) {
        return;
      }
    }
    issues.push(issue);
  }
}
