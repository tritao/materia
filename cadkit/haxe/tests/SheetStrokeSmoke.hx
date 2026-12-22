import cadkit.sheetmetal.KFactorTable;
import cadkit.sheetmetal.SheetBuilder;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetDiagnosis;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.SheetState;
import cadkit.sheetmetal.WallOutline;
import cadkit.sheetmetal.process.BendProcessResult;
import cadkit.sheetmetal.process.ProcessBendRule;
import cadkit.sheetmetal.process.ProcessTooling;

/** Manufacturing overbend preserves the authored blank; evaluation checks physical limits only. */
class SheetStrokeSmoke {
  static var checks:Int = 0;
  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }
  static function near(actual:Float, expected:Float, label:String):Void {
    check(Math.isFinite(actual) && Math.abs(actual - expected) < 1e-8, label);
  }
  static function diagnosis(code:String, action:Void->Void):Void {
    checks++;
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      if (failure.code == code) return;
      throw failure;
    }
    throw "Expected " + code;
  }
  static function altered(p:BendProcessResult, target:Float, loaded:Float, inner:Float,
      loadedRadius:Float):BendProcessResult {
    return {
      innerRadius: inner,
      loadedRadius: loadedRadius,
      targetAngle: target,
      loadedAngle: loaded,
      overbend: p.overbend,
      depth: p.depth,
      analyticDepth: p.analyticDepth,
      depthOffset: p.depthOffset,
      calibrated: p.calibrated,
      force: p.force,
      minimumFlange: p.minimumFlange,
      radiusBend: p.radiusBend,
      recommendedOpening: p.recommendedOpening
    };
  }
  public static function run():Int {
    checks = 0;
    var setup = new ProcessBendRule(new ProcessTooling("acute", "v12", 0.5, Math.PI / 6, 12, Math.PI / 6, 0.5));
    var stock = new SheetMaterial("stroke-steel",
      1.5, SheetDemoParts.kFactorsA(), setup, {uts: 400, yield: 250, youngs: 205000});
    for (sheet in [
      SheetDemoParts.p1(stock),
      SheetDemoParts.p2(stock),
      SheetDemoParts.p3(stock),
      SheetDemoParts.p4(stock),
      SheetDemoParts.p5(stock)
    ]) {
      var developed = sheet.evaluate(sheet.flat());
      var folded = sheet.evaluate(sheet.folded());
      check(sheet.material == stock, "manufacturing part owns explicitly selected stock");
      for (bend in sheet.bends()) {
        var process = setup.predict(stock, bend.angle, bend.edgeA.span.length());
        near(bend.radius, process.innerRadius, "manufacturing radius comes from selected process");
        near(developed.bend(bend.id).allowance,
          Math.abs(bend.angle) * (process.innerRadius + 0.38 * stock.thickness),
          "manufacturing blank uses the process radius on the K-table neutral axis");
        near(folded.bend(bend.id).curvedInnerRadius(), process.innerRadius, "released manufacturing radius");
      }
    }
    for (sign in [1.0, -1.0]) {
      var sheetPart = new SheetBuilder(stock), sheet = sheetPart.sheet;
      var base = sheetPart.wall(WallOutline.rectangle(60, 100));
      var side = sheetPart.flange(base, 1, 40, sign * Math.PI / 2, stock.defaultRadius(sign * Math.PI / 2));
      var other = sheetPart.flange(base, 3, 40, Math.PI / 2, stock.defaultRadius(Math.PI / 2));
      var bend = sheet.bends()[0];
      var second = sheet.bends()[1];
      var process = setup.predict(stock, bend.angle, 100);
      check(Math.abs(process.loadedAngle) > Math.abs(bend.angle), "physical springback needs overbend");
      var flat = new SheetState().set(bend.id, 0).set(second.id, 0);
      var length = sheet.evaluate(flat).bend(bend.id).allowance;
      sheet.checkStroke(bend.id, process);
      for (fraction in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        var state = new SheetState().set(bend.id, process.loadedAngle * fraction).set(second.id, second.angle);
        var evaluation = sheet.evaluate(state);
        var zone = evaluation.bend(bend.id);
        near(zone.allowance, length, "stroke conserves neutral length");
        near(zone.angle, process.loadedAngle * fraction, "stroke evaluates its measured angle");
        near(evaluation.bend(second.id).angle, second.angle, "other bend keeps its design angle");
        if (fraction == 1) near(zone.curvedInnerRadius(),
          process.loadedRadius,
          "loaded inner radius agrees with process");
      }
      var otherOverbend = new SheetState().set(bend.id, 0).set(second.id, second.angle * 1.01);
      var actual = otherOverbend.copy().set(bend.id, process.loadedAngle);
      var manufactured = sheet.evaluate(actual);
      near(manufactured.bend(second.id).angle, second.angle * 1.01, "actual prior bend can exceed its design target");
      near(manufactured.bend(bend.id).allowance, length, "actual angles preserve the blank");
      near(manufactured.bend(bend.id).curvedInnerRadius(),
        process.loadedRadius,
        "actual loaded radius uses fixed neutral length");
      var changedSource = otherOverbend.set(second.id, 0);
      near(actual.angle(second.id), second.angle * 1.01, "a copied state owns its angle snapshot");
      var fullTurn = flat.copy().set(bend.id, 2 * Math.PI);
      diagnosis("sheet.angle-full-turn", () -> {
        var result = sheet.evaluate(fullTurn);
      });
      diagnosis("sheet.invalid-state", () -> {
        var result = sheet.evaluate(new SheetState());
      });
      var unknown = flat.copy().set(9999, 0);
      diagnosis("sheet.missing-bend", () -> {
        var result = sheet.evaluate(unknown);
      });
      var reversed = flat.copy().set(bend.id, -bend.angle / 2);
      near(sheet.evaluate(reversed).bend(bend.id).angle,
        -bend.angle / 2,
        "actual geometry records a bend in the wrong direction");
      var t = process.targetAngle, l = process.loadedAngle, r = process.innerRadius, lr = process.loadedRadius;
      diagnosis("sheet.stroke-nonfinite", () -> {
        sheet.checkStroke(bend.id, altered(process, t, Math.NaN, r, lr));
      });
      diagnosis("sheet.stroke-target", () -> {
        sheet.checkStroke(bend.id, setup.predict(stock, sign * Math.PI / 3, 100));
      });
      diagnosis("sheet.stroke-loaded-angle", () -> {
        sheet.checkStroke(bend.id, altered(process, t, -l, r, lr));
      });
      diagnosis("sheet.stroke-loaded-angle", () -> {
        sheet.checkStroke(bend.id, altered(process, t, t * 0.9, r, lr));
      });
      diagnosis("sheet.stroke-loaded-angle", () -> {
        sheet.checkStroke(bend.id, altered(process, t, sign * 2 * Math.PI, r, lr));
      });
      diagnosis("sheet.stroke-inner-radius", () -> {
        sheet.checkStroke(bend.id, altered(process, t, l, r + 0.1, lr));
      });
      diagnosis("sheet.stroke-loaded-radius", () -> {
        sheet.checkStroke(bend.id, altered(process, t, l, r, -0.1));
      });
      diagnosis("sheet.stroke-neutral-length", () -> {
        sheet.checkStroke(bend.id, altered(process, t, l, r, lr + 0.1));
      });
      near(sheet.bend(bend.id).angle, sign * Math.PI / 2, "stroke leaves authored target intact");
      near(sheet.evaluate(flat).bend(bend.id).allowance, length, "stroke leaves developed blank intact");
    }
    var sharpStock = new SheetMaterial("sharp-state", 1, new KFactorTable([0], [0.5]), null);
    var sharpPart = new SheetBuilder(sharpStock), sharp = sharpPart.sheet;
    var sharpBase = sharpPart.wall(WallOutline.rectangle(60, 100));
    var sharpSide = sharpPart.flange(sharpBase, 1, 40, Math.PI / 2, 0);
    var negativeRadius = sharp.folded().set(sharp.bends()[0].id, Math.PI * 0.6);
    diagnosis("sheet.negative-inner-radius", () -> {
      var result = sharp.evaluate(negativeRadius);
    });
    return checks;
  }
}
