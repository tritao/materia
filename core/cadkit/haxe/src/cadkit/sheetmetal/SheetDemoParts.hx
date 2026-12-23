package cadkit.sheetmetal;

import materia.project.MaterialLibrary;
import materialkit.sheetmetal.KFactorTable;
import spatialkit.Vec2;

/** Dimensioned acceptance parts shared by sheet, tooling and planning tests. All dimensions are mm.
 * Omitted stock selects the authored reference radius; supplied stock derives the radius on rebuild.
 */
class SheetDemoParts {
  /** Authored reference-part radius; process-driven parts derive theirs from selected tooling. */
  public static inline var RADIUS:Float = 1;
  public static function materialA():SheetMaterial {
    var grade = MaterialLibrary.require("mild-steel");
    return new SheetMaterial(grade.id, 1.5, kFactorsA(), null, grade.mechanical, RADIUS / 1.5);
  }
  /** Material A's neutral axis, shared by fixtures that bend it with a process (K = 0.38). */
  public static function kFactorsA():KFactorTable {
    return new KFactorTable([0], [0.38]);
  }

  /** 100 along the bend, 60 outside base, 40 outside height. */
  public static function p1(?material:SheetMaterial):Sheet {
    var part = new SheetBuilder(material == null ? materialA() : material);
    var sheet = part.sheet;
    var radius = sheet.material.defaultRadius(Math.PI / 2);
    var setback = BendDimensions.outsideSetback(sheet.thickness(), radius, Math.PI / 2);
    var base = part.wall(WallOutline.rectangle(60 - setback, 100));
    part.flange(base, 1, 40 - setback, Math.PI / 2, radius);
    return sheet;
  }
  /** 120 long, 60 outside width, equal 40 outside flanges. */
  public static function p2(?material:SheetMaterial):Sheet {
    return channel(false, material);
  }
  /** 120 long, 60 outside web, 40 outside legs in opposite directions (78.5 overall height). */
  public static function p3(?material:SheetMaterial):Sheet {
    return channel(true, material);
  }
  static function channel(opposite:Bool, ?material:SheetMaterial):Sheet {
    var part = new SheetBuilder(material == null ? materialA() : material);
    var sheet = part.sheet;
    var radius = sheet.material.defaultRadius(Math.PI / 2);
    var setback = BendDimensions.outsideSetback(sheet.thickness(), radius, Math.PI / 2);
    var secondAngle = opposite ? -Math.PI / 2 : Math.PI / 2;
    var secondRadius = sheet.material.defaultRadius(secondAngle);
    var secondSetback = BendDimensions.outsideSetback(sheet.thickness(), secondRadius, secondAngle);
    var base = part.wall(WallOutline.rectangle(60 - setback - secondSetback, 120));
    part.flange(base, 1, 40 - setback, Math.PI / 2, radius);
    part.flange(base, 3, 40 - secondSetback, secondAngle, secondRadius);
    return sheet;
  }
  /** Hat: 120 long, 60 outside crown, 40 height and 20 outside lips; overall width 97. */
  public static function p4(?material:SheetMaterial):Sheet {
    var part = new SheetBuilder(material == null ? materialA() : material);
    var sheet = part.sheet;
    var radius = sheet.material.defaultRadius(Math.PI / 2);
    var setback = BendDimensions.outsideSetback(sheet.thickness(), radius, Math.PI / 2);
    var lipRadius = sheet.material.defaultRadius(-Math.PI / 2);
    var lipSetback = BendDimensions.outsideSetback(sheet.thickness(), lipRadius, -Math.PI / 2);
    var base = part.wall(WallOutline.rectangle(60 - 2 * setback, 120));
    for (edge in [1, 3]) {
      var side = part.flange(base, edge, 40 - setback - lipSetback, Math.PI / 2, radius);
      part.flange(side, 1, 20 - lipSetback, -Math.PI / 2, lipRadius);
    }
    return sheet;
  }
  /** Open-corner tray: 150 by 100 by 25 outside, with 2 mm square corner reliefs. */
  public static function p5(?material:SheetMaterial):Sheet {
    var part = new SheetBuilder(material == null ? materialA() : material);
    var sheet = part.sheet;
    var radius = sheet.material.defaultRadius(Math.PI / 2);
    var setback = BendDimensions.outsideSetback(sheet.thickness(), radius, Math.PI / 2);
    var w = 150 - 2 * setback;
    var h = 100 - 2 * setback;
    var g = 2.0;
    var base = part.wall(WallOutline.polygon([
      new Vec2(g, 0),
      new Vec2(w - g, 0),
      new Vec2(w - g, g),
      new Vec2(w, g),
      new Vec2(w, h - g),
      new Vec2(w - g, h - g),
      new Vec2(w - g, h),
      new Vec2(g, h),
      new Vec2(g, h - g),
      new Vec2(0, h - g),
      new Vec2(0, g),
      new Vec2(g, g)
    ]));
    for (edge in [0, 3, 6, 9]) {
      part.flange(base, edge, 25 - setback, Math.PI / 2, radius);
    }
    return sheet;
  }
}
