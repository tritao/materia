import archkit.Plan;
import archkit.ServiceReview;
import framingkit.ConnectionAudit;
import framingkit.ResolvedFraming;
import framingkit.ServiceFrameSteel;
import framingkit.ShopPanels.LorryLimits;
import framingkit.ShopPanels.ShopPanel;
import framingkit.authoring.CableRun;
import framingkit.authoring.WorkshopFrame;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

final base = Embed.text("../../examples/housing-t2-m3.hxon");
/** What the houses share. Each adds its own windows and front joint. */
final change = Embed.text("../../examples/housing-panels.hxon");

function open(file:String, settings:String):Result<Plan, String> {
  final files = [
    "housing-t2-m3.hxon" => base,
    "housing-panels.hxon" => settings,
    "housing-t2-m3-panels.hxon" => Embed.text("../../examples/housing-t2-m3-panels.hxon"),
    "housing-t1.hxon" => Embed.text("../../examples/housing-t1.hxon"),
    "housing-t1-panels.hxon" => Embed.text("../../examples/housing-t1-panels.hxon")
  ];
  final variant = try DocumentVariant.load(file, path -> {
    final text = files.get(path);
    return text == null ? Err('Missing $path') : Ok(text);
  });
  return variant == null ? Err("Expected a variant") : FramingPipeline.load(variant.source);
}

function house(settings:String):Result<Plan, String> return open("housing-t2-m3-panels.hxon", settings);

function panels(plan:Plan):Array<ShopPanel> return ShopPanel.all(new ResolvedFraming(plan.building)).unwrap();

function carried(p:ShopPanel):String return new LorryLimits().carry(p.length, p.height, p.thickness);

@:test function onlySplitGablesFitAnOrdinaryLorry():Void {
  final whole = panels(FramingPipeline.load(base).unwrap());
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
  final before = FramingPipeline.load(base).unwrap(), after = house(change).unwrap();
  for (id in ["cb1", "cb2", "cb3", "cb4"]) Expect.that(Math.abs(area(before, id) - area(after, id)) < 1e-6);
}

@:test function panelWeightCountsOnlyWorkshopLayers():Void {
  final bare = panels(FramingPipeline.load(base).unwrap());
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
    Expect.that(c.base >= 600 - 0.001 && c.base + c.height <= 2800.001);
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
  Expect.that(Math.abs(trial.glazing - 1.2 * 1.4 * ShopPanel.openingWeight) < 1e-9);
  final garden = split.find(p -> p.id == "fd1") ?? throw new Exception("Missing garden panel");
  Expect.equal(garden.glazing, 0.0);
}

@:test function everyWallDeviceBelongsToAPanel():Void {
  final plan = house(change).unwrap();
  final cables = CableRun.all(plan, panels(plan));
  Expect.equal(cables.length, 54);
  // Eight ceiling lights, two fans and the telecom entries from the street and the roof have no wall panel.
  final hanging = cables.filter(c -> c.panel == null);
  Expect.equal(hanging.length, 12);
  Expect.equal(hanging.exists(c -> c.device.z < 2800 && c.device.device != "street-entry"), false);
}

@:test function workshopBoardReachesTheCeiling():Void {
  final plan = house(change).unwrap();
  final lining = plan.building.storeys[0].walls.find(w -> w.id == "b6")?.assembly?.layers?.find(l -> l.id == "cb1");
  for (parts in plan.building.roomCeilings) Expect.equal(parts[0].bottom, lining?.workshopTop ?? 0);
}

@:test function panelHouseHasNoServiceClashes():Void
  Expect.equal([for (c in ServiceReview.clashes(house(change).unwrap()).unwrap()) '${c.run} ${c.other}'].join(", "),
    "");

@:test function oneBedroomHouseUsesTheSamePanelSettings():Void {
  final plan = open("housing-t1-panels.hxon", change).unwrap();
  Expect.equal(plan.label, "Casa Pátio T1 · Workshop wall panels");
  final split = panels(plan);
  Expect.equal(split.length, 19);
  for (p in split) {
    Expect.that(carried(p) != "OVERSIZE");
    Expect.equal(p.layers > 0, p.run.wall.assembly.id == "c2");
  }
  Expect.equal(new ConnectionAudit(new ResolvedFraming(plan.building)).errors, 0);
  Expect.equal(ServiceReview.clashes(plan).unwrap().length, 0);
}

@:test function waterFramesHoldThePipes():Void {
  final plan = house(change).unwrap();
  final frames = ServiceFrameSteel.resolve(plan.building);
  Expect.equal(frames.length, 2);
  for (steel in frames) {
    final s = steel.spec, frame = new WorkshopFrame(plan, steel);
    for (p in steel.parts) {
      final box = ServiceFrameSteel.box(p);
      Expect.that(Math.abs(box.low[1] - s.y) < 0.001 && Math.abs(box.size[1] - 41) < 0.001);
      Expect.that(box.low[0] >= s.x - 0.001 && box.low[0] + box.size[0] <= s.x + s.width + 0.001);
      Expect.that(box.low[2] >= -0.001 && box.low[2] + box.size[2] <= s.height + 0.001);
    }
    // Two pipes link the frames, and each frame reports both.
    Expect.equal(frame.ends.filter(e -> e.to != "").length, 2);
  }
}

@:test function framesAreChecked():Void {
  function rejects(from:String, to:String, reason:String):Void {
    Expect.that(change.contains(from));
    switch house(change.replace(from, to)) {
      case Ok(_): Expect.that(false);
      case Err(error): Expect.that(error.contains(reason));
    }
  }
  rejects("rails = [1100mm]", "rails = [1400mm]", "overlap or are out of order");
  rejects("rails = [1100mm]", 'rails = [1100mm] profile = "C1"', "Unknown stud profile");
  // A post in line with the shower riser is reported as a clash.
  final moved = house(change.replace("along = 159mm", "along = 130mm")).unwrap();
  Expect.that(ServiceReview.clashes(moved).unwrap().exists(c -> c.other.startsWith("fd10/")));
}
