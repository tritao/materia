import archkit.PanelPlug;
import archkit.Plan;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.ShopPanels.LorryLimits;
import framingkit.ShopPanels.ShopPanel;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;

final base = Embed.text("../../examples/housing-t2-m3.hxon");
final change = Embed.text("../../examples/housing-t2-m3-panels.hxon");

function house(variant:String):Result<Plan, String> return Plan.load(DocumentVariant.compose(variant, base).unwrap());

function panels(plan:Plan):Array<ShopPanel> return ShopPanel.all(new ResolvedFraming(plan.building)).unwrap();

function carried(p:ShopPanel):String return new LorryLimits().carry(p.length, p.height, p.thickness);

@:test function onlySplitGablesFitAnOrdinaryLorry():Void {
  final whole = panels(Plan.load(base).unwrap());
  Expect.equal(whole.length, 18);
  Expect.equal([for (p in whole) if (carried(p) == "OVERSIZE") p.id].join(" "), "b2 b3 b4 b5");
  final split = panels(house(change).unwrap());
  Expect.equal(split.length, 23);
  Expect.equal(split.exists(p -> carried(p) == "OVERSIZE"), false);
}

@:test function lorryPositionsRespectHeightAndWidth():Void {
  final limits = new LorryLimits();
  Expect.equal(limits.carry(5000, 2800, 100), "upright");
  Expect.equal(limits.carry(2700, 3800, 250), "on end");
  Expect.equal(limits.carry(14000, 2800, 100), "OVERSIZE");
  Expect.equal(limits.carry(4200, 3900, 250), "OVERSIZE");
}

@:test function workshopLayersStopAtEveryPanelJoint():Void {
  final frame = new ResolvedFraming(house(change).unwrap().building);
  Expect.equal(new ConnectionAudit(frame).errors, 0);
  for (run in frame.walls) {
    final seam = run.wall.panelBreak;
    if (seam == null) continue;
    final joint = seam.along - run.wall.startTrim;
    for (p in run.sheathing) {
      final layer = p.source, c = p.component;
      if (layer == null || !p.inWorkshop() || layer.face != "exterior") continue;
      final clear = c.along + c.width <= joint - layer.jointSetback + 0.001
        || c.along >= joint + layer.jointSetback - 0.001;
      Expect.that(clear);
    }
  }
}

@:test function closingStripsKeepTheFinishedArea():Void {
  function area(plan:Plan, id:String):Float {
    var sum = 0.0;
    for (run in new ResolvedFraming(plan.building).walls) for (p in run.sheathing)
      if (p.source?.id == id) sum += p.area() / 1e6;
    return sum;
  }
  final before = Plan.load(base).unwrap(), after = house(change).unwrap();
  for (id in ["cb1", "cb2", "cb3", "cb4"]) Expect.that(Math.abs(area(before, id) - area(after, id)) < 1e-6);
}

@:test function panelWeightCountsOnlyWorkshopLayers():Void {
  final bare = panels(Plan.load(base).unwrap());
  for (p in bare) Expect.equal(p.layers, 0.0);
  final split = panels(house(change).unwrap());
  for (p in split) Expect.equal(p.layers > 0, p.run.wall.assembly.id == "c2");
  final trial = split.find(p -> p.id == "b6") ?? throw new Exception("Missing trial panel");
  final lined = trial.run.sheathing.filter(p -> p.inWorkshop());
  Expect.that(Math.abs(trial.steel - (bare.find(p -> p.id == "b6")?.steel ?? 0)) < 1e-9);
  Expect.that(lined.length > 0 && trial.closingOutside > 0);
}

@:test function workshopSettingsAreChecked():Void {
  function rejects(from:String, to:String, reason:String):Void {
    Expect.that(change.contains(from));
    switch house(change.replace(from, to)) {
      case Ok(_): Expect.that(false);
      case Err(error): Expect.that(error.contains(reason));
    }
  }
  rejects('set "cb2" { fitted = "workshop" }', 'set "cb2" { fitted = "shed" }',
    '"shed" is not allowed, expected one of "site", "workshop"');
  rejects('set "cb6" { fitted = "workshop" }', 'set "cb6" { fitted = "workshop" jointSetback = 9mm }',
    "opening return");
  rejects('fitted = "workshop" jointSetback = 100mm', "jointSetback = 100mm", "need a workshop layer");
  rejects('set "cb2" { fitted = "workshop" }', 'set "cb2" { fitted = "workshop" workshopBase = 9mm workshopTop = 9mm }',
    "no height left");
  rejects('set "d1" { fitted = "workshop" }', 'set "d1" { fitted = "shed" }',
    '"shed" is not allowed, expected one of "site", "workshop"');
}

@:test function insideStaysOpenAtFixings():Void {
  for (run in new ResolvedFraming(house(change).unwrap().building).walls) for (p in run.sheathing) {
    final layer = p.source, c = p.component;
    if (layer == null || (layer.id != "cb1" && layer.id != "cb5") || !p.inWorkshop()) continue;
    Expect.that(c.base >= 600 - 0.001 && c.base + c.height <= 2650.001);
    // Every inside wall is fixed through this one, as well as the walls at both ends.
    for (node in run.junctions) {
      final at = (run.wall.vertical ? node.y - run.wall.y : node.x - run.wall.x) - run.wall.startTrim;
      final x = Math.max(0, Math.min(run.wall.span(), at));
      Expect.that(c.along + c.width <= x - 299.999 || c.along >= x + 299.999);
    }
  }
}

@:test function workshopWindowsAddWeight():Void {
  final split = panels(house(change).unwrap());
  final trial = split.find(p -> p.id == "b6") ?? throw new Exception("Missing trial panel");
  Expect.that(Math.abs(trial.glazing - 1.2 * 1.2 * ShopPanel.openingWeight) < 1e-9);
  final garden = split.find(p -> p.id == "fd1") ?? throw new Exception("Missing garden panel");
  Expect.equal(garden.glazing, 0.0);
}

@:test function everyDevicePlugsInAboveTheCeiling():Void {
  final plan = house(change).unwrap();
  final plugs = PanelPlug.all(plan, panels(plan));
  Expect.equal(plugs.length, 47);
  // Eight ceiling lights and two fans have no wall panel.
  final hanging = plugs.filter(p -> p.panel == null);
  Expect.equal(hanging.length, 10);
  Expect.equal(hanging.exists(p -> p.device.z < 2650), false);
  for (p in plugs) {
    Expect.that(p.plug.z > 2650);
    Expect.that(p.length >= p.plug.z - p.device.z);
  }
}
