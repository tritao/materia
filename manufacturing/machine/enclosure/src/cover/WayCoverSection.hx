package materia.machine.enclosure.cover;

import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.BoltedFace;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.component.Procurement.ProcurementRequirement;
import materia.machine.enclosure.cover.WayCoverCatalog.WayCoverRow;
import materia.machine.enclosure.cover.WayCoverPlan.CoverShape;
import std.thread.Once;

private typedef SectionRect = {
  final halfWidth:Float;
  final y0:Float;
  final y1:Float;
}

/** Which piece of a way cover a `WayCoverSection` is. */
enum WayCoverRole {
  /** The flange that bolts to the fixed member, with the first skin. */
  Fixed;
  /** A loose skin between the two. */
  Sleeve;
  /** The flange that bolts to the moving member, with the last skin and the wiper. */
  Moving;
}

/**
 * One piece of a way cover (`WayCover.install` places them): an end flange with its skin, or a loose skin. All pieces of one
 * cover are one purchase: the fixed flange carries the BOM line and the rest are included in it.
 *
 * Frame of a flange: the mounting plane at z = 0 with the cover's axis through the origin, +Z into the plate and on along the
 * skin, +X across the opening and +Y up; the moving flange is the fixed one turned to face the other way. A loose skin starts
 * at z = 0 and runs along +Z. The flange's holes are a clamped `BoltedFace` drilled to suit the host.
 */
class WayCoverSection extends MachineComponent {

  public function new(public final plan:WayCoverPlan, public final role:WayCoverRole, public final level:Int) {
    final row = plan.row;
    final width = plan.width;
    final height = plan.height;
    final stroke = plan.stroke;
    final space = plan.space;
    if (level < 0 || level > plan.levels) throw 'Way cover ${row.id} has skins 0 to ${plan.levels}, not $level';
    if (role == Fixed && level != plan.fixedLevel()) throw 'The fixed flange carries skin ${plan.fixedLevel()}';
    if (role == Moving && level != plan.movingLevel()) throw 'The moving flange carries skin ${plan.movingLevel()}';
    if (role == Sleeve && (level < 1 || level >= plan.levels)) throw "A loose skin is neither the first nor the last";
    super(purchaseNumber(row, width, height, stroke, space,
      plan.shape) + (if (role == Fixed) "" else if (role == Moving) "-M" else '-S$level'),
      row.description + ", " + Dimension.format(width) + " x " + Dimension.format(height) + " opening, "
      + Dimension.format(stroke) + " mm stroke"
      + (plan.shape.open ? ", box cover" : "")
      + (if (role == Fixed) "" else if (role == Moving) " (moving flange and skin)" else ' (skin $level)'),
      row.material,
      true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null),
      selectionRequirements(row.id, width, height, stroke, space, plan.shape.open, plan.shape.reversed)));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(row.basis));
    if (role != Fixed) includedInPurchase(purchaseNumber(row, width, height, stroke, space, plan.shape));
    addFacet(CollisionHullFacet.fromBoxes(collisionBoxes()));
  }

  /** Convex wall boxes around the hollow opening so nested covers clear each other and enclosed ways. */
  function collisionBoxes():Array<Array<Float>> {
    final boxes:Array<Array<Float>> = [];
    final row = plan.row;
    final w = plan.innerHalfWidth(level);
    function addRing(outerHalf:Float, oy0:Float, oy1:Float, innerHalf:Float, iy0:Float, iy1:Float,
        z0:Float, z1:Float):Void {
      if (!(z1 > z0) || !(oy1 > oy0)) return;
      if (outerHalf > innerHalf) {
        boxes.push([-outerHalf, oy0, z0, -innerHalf, oy1, z1]);
        boxes.push([innerHalf, oy0, z0, outerHalf, oy1, z1]);
      }
      final span = Math.min(outerHalf, innerHalf);
      if (span > 0 && oy1 > iy1) boxes.push([-span, Math.max(oy0, iy1), z0, span, oy1, z1]);
      if (span > 0 && iy0 > oy0) boxes.push([-span, oy0, z0, span, Math.min(oy1, iy0), z1]);
    }
    if (role == Sleeve) {
      addRing(w + row.wall, plan.outerLow(level), plan.outerHigh(level), w, plan.innerLow(level),
        plan.innerHigh(level), 0, plan.looseSkin());
    } else {
      addRing(plateHalf(), plan.plateLow(), plan.plateHigh(), plan.width / 2, plan.openingLow(),
        plan.openingHigh(), 0, row.flangeThickness);
      addRing(w + row.wall, plan.outerLow(level), plan.outerHigh(level), w, plan.innerLow(level),
        plan.innerHigh(level), row.flangeThickness, row.flangeThickness + plan.flangeSkin());
    }
    return boxes;
  }

  /** Readable purchase identity; full family and dimensional selection remain structured BOM requirements. */
  public static function purchaseNumber(row:WayCoverRow, width:Float, height:Float, stroke:Float, space:Float,
      ?shape:CoverShape):String {
    var code = row.purchaseCode;
    if (code == null) code = row.id;
    final readable =
      'WAYCOVER-$code-${Dimension.format(width)}x${Dimension.format(height)}-S${Dimension.format(stroke)}-L${Dimension.format(space)}'
      + (shape != null && shape.open ? "-B" : "") + (shape != null && shape.reversed ? "-R" : "");
    final inputs = [width, height, stroke, space];
    var lossless = true;
    for (value in inputs) {
      if (Float.parse(Dimension.format(value).trim()).unwrapOr(Float.NaN) != value) {
        lossless =
          false;
      }
    }
    if (readable.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH - 4 && lossless) return readable;
    return materia.machine.component.PartNumbers.geometry("WAYCOVER", "COVER",
      materia.machine.component.PartNumbers.exactKey({
        row: row.id, dimensions: inputs, open: shape != null && shape.open, reversed: shape != null && shape.reversed
      }));
  }

  /** The direct component's intent and its recipe describe the same purchased cover, including its family and section. */
  static function selectionRequirements(row:String, width:Float, height:Float, stroke:Float, space:Float, open:Bool,
      reversed:Bool):Array<ProcurementRequirement> return [
        ProcurementCodec.choice("row", row),
        ProcurementCodec.choice("section", open ? "Box" : "Ring"),
        ProcurementCodec.choice("nesting", reversed ? "GrowsToFixed" : "GrowsToMoving"),
        ProcurementCodec.requirement("width", "mm", null, null, width),
        ProcurementCodec.requirement("height", "mm", null, null, height),
        ProcurementCodec.requirement("stroke", "mm", null, null, stroke),
        ProcurementCodec.requirement("space", "mm", null, null, space)
      ];

  /** The face the flange bolts down by. */
  override public function fasteningFaces():Array<BoltedFace> {
    if (role == Sleeve) return [];
    final row = plan.row;
    if (holes().length < 3) {
      throw 'Way cover flange ${designation} has ${holes().length} holes on its host: the host faces cover heights ${plan.shape.hostMin} to ${plan.shape.hostMax} mm, '
        + 'half width ${plan.shape.hostHalfWidth}; the plate is ${plan.plateHalf() * 2} wide and its roof lip is at ${plan.plateHigh() - row.lip / 2} mm';
    }
    return [BoltedFace.clamped(role == Fixed ? "fixed" : "moving",
      BoltedFace.frameOf({x: 0, y: 0, z: 0}, {x: 0, y: 0, z: 1}, {x: 1, y: 0, z: 0}),
      holes(),
      row.clearance,
      row.flangeThickness, {size: row.screw, drawn: false, washer: true})];
  }

  /** Half the width of this flange's plate: the largest skin and its lip; the moving flange is cut back to its host face if that is narrower. */
  function plateHalf():Float return role == Moving ? plan.plateHalf() : plan.fullPlateHalf();

  /**
   * The flange holes in its face frame: along the middle of the lip, at most `holePitch` apart. An open cover has no bottom row; its
   * holes are only where the host face exists (`CoverShape.hostMin`/`hostMax`, heights above the surface), at least an edge distance in.
   */
  public function holes():Array<{x:Float, y:Float}> {
    final hx = plateHalf() - plan.row.lip / 2;
    final out:Array<{x:Float, y:Float}> = [];
    if (!plan.shape.open) {
      final hy = plan.outerHeight() / 2 - plan.row.lip / 2;
      final nx = Math.ceil(2 * hx / plan.row.holePitch), ny = Math.ceil(2 * hy / plan.row.holePitch);
      for (i in 0...nx + 1) {
        for (sy in [-1, 1]) out.push({x: -hx + 2 * hx * i / nx, y: sy * hy});
      }
      for (j in 1...ny) {
        for (sx in [-1, 1]) out.push({x: sx * hx, y: -hy + 2 * hy * j / ny});
      }
      return out;
    }
    final screw = plan.row.screw;
    final edge = 1.5 * Float.parse(screw == "" ? "" : screw.slice(screw.indexAfter(screw.startIndex())).trim())
      .unwrapOr(Float.NaN) + 0.5,
      hostLow = plan.shape.hostMin + edge,
      hostHigh = plan.shape.hostMax - edge;
    final roof = plan.plateHigh() - plan.row.lip / 2;
    // Across the roof lip, as far as the host face goes; walls' lips only when the plate's walls are over the host too.
    final hxRoof = role == Moving ? Math.min(hx, plan.shape.hostHalfWidth - edge) : hx;
    if (roof >= hostLow - 1e-9 && roof <= hostHigh + 1e-9) {
      final nx = Math.max(3, Math.ceil(2 * hxRoof / plan.row.holePitch)).toInt();
      for (i in 0...nx + 1) out.push({x: -hxRoof + 2 * hxRoof * i / nx, y: roof});
    }
    // A plate cut back to its host has no lips on its walls.
    if (plateHalf() < plan.fullPlateHalf() - 1e-9) return out;
    // The walls' lips: from the roof down (or from the top of the host face) to the lowest host height, at most a pitch apart.
    final top = Math.min(roof - (out.length > 0 ? 10 : 0), hostHigh),
      bottom = Math.max(hostLow, WayCoverPlan.FLOOR_GAP + edge);
    if (top >= bottom - 1e-9) {
      final ny = Math.max(1, Math.ceil((top - bottom) / plan.row.holePitch)).toInt();
      for (j in 0...ny + 1) {
        final y = top - (top - bottom) * j / ny;
        for (sx in [-1, 1]) out.push({x: sx * hx, y: y});
      }
    }
    return out;
  }

  override public function machinable():Bool return role != Sleeve;

  /** A box centred across the frame (x), `y0` to `y1` up and `z0` to `z1` along. */
  static function slab(b:DocumentBuilder, rect:SectionRect, z0:Float, z1:Float):Feature
    return b.boxBetween(-rect.halfWidth, rect.halfWidth, rect.y0, rect.y1, z0, z1);

  /** The solid between an outer and an inner section: both rectangles are given by their half width and height range. */
  static function ring(b:DocumentBuilder, outer:SectionRect, inner:SectionRect, z0:Float, z1:Float,
      name:String):Feature
    return b.label(b.cutAll(slab(b, outer, z0, z1), [slab(b, inner, z0 - 1, z1 + 1)],
      [name + " opening"]), name);

  function skin(b:DocumentBuilder, z0:Float, z1:Float):Feature {
    final row = plan.row;
    final w = plan.innerHalfWidth(level);
    return ring(b, {halfWidth: w + row.wall, y0: plan.outerLow(level), y1: plan.outerHigh(level)},
      {halfWidth: w, y0: plan.innerLow(level), y1: plan.innerHigh(level)}, z0, z1, "Skin");
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final row = plan.row;
    if (role == Sleeve) {
      // The slide lip at the start end rides on the next smaller skin, which is how a loose skin is held and touches its parent.
      final w = plan.innerHalfWidth(level);
      final g = row.gap;
      final open = plan.shape.open;
      final shell = skin(b, 0, plan.looseSkin());
      final lip = plan.shape
        .reversed // Nesting that grows toward the fixed end: the parent is the larger skin, so the lip is on the outside of this one.
        ?ring(b, {
          halfWidth: w + row.wall + g,
          y0: open ? WayCoverPlan.FLOOR_GAP : plan.outerLow(level) - g,
          y1: plan.outerHigh(level) + g
        }, {
          halfWidth: w + row.wall,
          y0: open ? WayCoverPlan.FLOOR_GAP - 1 : plan.outerLow(level),
          y1: plan.outerHigh(level)
        }, 0, WayCoverPlan.LIP, "Slide lip"):ring(b, {
          halfWidth: w,
          y0: open ? WayCoverPlan.FLOOR_GAP : plan.innerLow(level),
          y1: plan.innerHigh(level)
        }, {
          halfWidth: w - g,
          y0: open ? WayCoverPlan.FLOOR_GAP - 1 : plan.innerLow(level) + g,
          y1: plan.innerHigh(level) - g
        }, 0, WayCoverPlan.LIP, "Slide lip");
      return b.label(b.unionAll([shell, lip]), "Loose skin");
    }
    final parts = [
      ring(b, {halfWidth: plateHalf(), y0: plan.plateLow(), y1: plan.plateHigh()},
        {halfWidth: plan.width / 2, y0: plan.openingLow(), y1: plan.openingHigh()}, 0, row.flangeThickness, "Plate"),
      skin(b, row.flangeThickness, row.flangeThickness + plan.flangeSkin())
    ];
    // The wiper pad: a lip hugging the protected profile, from the opening out to the first skin, standing on the plate's inner face.
    if (role == Moving) {
      parts.push(ring(b, {
        halfWidth: plan.innerHalfWidth(0),
        y0: plan.shape.open ? WayCoverPlan.FLOOR_GAP : plan.innerLow(0),
        y1: plan.innerHigh(0)
      }, {
        halfWidth: plan.width / 2,
        y0: plan.openingLow(),
        y1: plan.openingHigh()
      },
        row.flangeThickness, row.flangeThickness + row.wiper, "Wiper pad"));
    }
    return b.label(b.unionAll(parts), role == Moving ? "Moving flange" : "Fixed flange");
  }

  static final recipe = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.cover.way-cover-section",
      [
        ComponentRecipeSupport.choice("row", WayCoverCatalog.ids(), WayCoverCatalog.ids()[0]),
        ComponentRecipeSupport.choice("role", ["Fixed", "Sleeve", "Moving"], "Fixed"),
        ComponentRecipeSupport.count("level", 0),
        ComponentRecipeSupport.length("width", 40),
        ComponentRecipeSupport.length("height", 40),
        ComponentRecipeSupport.length("stroke", 300),
        ComponentRecipeSupport.length("space", 120),
        ComponentRecipeSupport.choice("section", ["Ring", "Box"], "Ring"),
        ComponentRecipeSupport.length("hostMin", 0),
        ComponentRecipeSupport.length("hostMax", 100000),
        ComponentRecipeSupport.length("hostHalfWidth", 100000),
        ComponentRecipeSupport.choice("nesting", ["GrowsToMoving", "GrowsToFixed"], "GrowsToMoving")
      ],
      v -> {
        final shape:CoverShape = {
          open: v.token("section") == "Box",
          hostMin: v.number("hostMin"),
          hostMax: v.number("hostMax"),
          hostHalfWidth: v.number("hostHalfWidth"),
          reversed: v.token("nesting") == "GrowsToFixed"
        };
        final row = WayCoverCatalog.get(v.token("row")),
          plan = WayCoverPlan(row, v.number("width"), v.number("height"), v.number("stroke"), v.number("space"),
            shape);
        final role = switch v.token("role") {
          case "Sleeve": Sleeve;
          case "Moving": Moving;
          default: Fixed;
        };
        // The defaults describe the fixed flange; the other roles name the skin they are.
        return WayCoverSection(plan, role,
          if (role == Fixed) plan.fixedLevel() else if (role == Moving) plan.movingLevel() else v.integer("level"));
      },
        true).numbered(v -> {
      final row = WayCoverCatalog.get(v.token("row"));
      final base = purchaseNumber(row, v.number("width"), v.number("height"), v.number("stroke"), v.number("space"), {
        open: v.token("section") == "Box",
        hostMin: 0,
        hostMax: 0,
        hostHalfWidth: 0,
        reversed: v.token("nesting") == "GrowsToFixed"
      });
      return if (v.token("role") == "Fixed") base else if (v.token("role") == "Moving") base + "-M" else base + "-S"
        + v.integer("level");
    }).procured(_ -> Buy(null, null, null)).requiring(v -> selectionRequirements(v.token("row"), v.number("width"),
      v.number("height"), v.number("stroke"), v.number("space"),
      v.token("section") == "Box", v.token("nesting") == "GrowsToFixed")));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues()
    .setToken("row", plan.row.id)
    .setToken("role", '$role')
    .setInteger("level", level)
    .setNumber("width", plan.width)
    .setNumber("height", plan.height)
    .setNumber("stroke", plan.stroke)
    .setNumber("space", plan.space)
    .setToken("section", plan.shape.open ? "Box" : "Ring")
    .setNumber("hostMin", plan.shape.hostMin)
    .setNumber("hostMax", Math.min(plan.shape.hostMax, 100000))
    .setNumber("hostHalfWidth", Math.min(plan.shape.hostHalfWidth, 100000))
    .setToken("nesting", plan.shape.reversed ? "GrowsToFixed" : "GrowsToMoving")
    .setToken("material", materialSpec());
}
