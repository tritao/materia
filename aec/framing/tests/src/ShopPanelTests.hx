import materia.arch.Plan;
import materia.arch.ServiceReview;
import materia.framing.ConnectionAudit;
import materia.framing.ResolvedFraming;
import materia.framing.ServiceFrameSteel;
import materia.framing.ShopPanels.LorryLimits;
import materia.framing.ShopPanels.ShopPanel;
import materia.framing.authoring.FramingPipeline;
import materia.framing.authoring.WorkshopFrame;
import materia.mep.CableRun;
import materia.mep.MepAuthoring;
import std.document.DocumentVariant;
import std.test.Expect;

final change = Embed.text("../../examples/housing-panels.hxon");

function open(file:String, settings:String):Result<Plan, String> {
  final variant = try DocumentVariant.load(file, path -> HouseFiles.read(path, ["housing-panels.hxon" => settings]));
  return variant == null
    ? Err("Expected a variant") : FramingPipeline.load(variant.source, extensions: MepAuthoring.extensions());
}

function house(settings:String):Result<Plan, String> return open("housing-t2-panels.hxon", settings);

function panels(plan:Plan):Array<ShopPanel> return ShopPanel.all(ResolvedFraming(plan.building)).unwrap();

function carried(p:ShopPanel):String return LorryLimits().carry(p.length, p.height, p.thickness);

@:test function onlySplitGablesFitAnOrdinaryLorry():Void {
  final whole = panels(HouseFiles.load("housing-t2.hxon"));
  Expect.equal(whole.length, 18);
  Expect.equal([for (p in whole) if (carried(p) == "OVERSIZE") p.id].length, 4);
  final split = panels(house(change).unwrap());
  Expect.equal(split.length, 23);
  Expect.equal(split.exists(p -> carried(p) == "OVERSIZE"), false);
}

@:test function lorryPositionsRespectHeightAndWidth():Void {
  final limits = LorryLimits();
  Expect.equal(limits.carry(5000, 2800, 100), "upright");
  Expect.equal(limits.carry(2700, 3800, 250), "on end");
  Expect.equal(limits.carry(14000, 2800, 100), "OVERSIZE");
  Expect.equal(limits.carry(4200, 3900, 250), "OVERSIZE");
}

@:test function workshopLayersStopAtEveryPanelJoint():Void {
  final frame = ResolvedFraming(house(change).unwrap().building);
  Expect.equal(ConnectionAudit(frame).errors, 0);
  for (run in frame.walls) {
    final seam = run.wall.panelBreak;
    if (seam == null) continue;
    final joint = seam.along - run.wall.startTrim;
    for (p in run.sheathing) {
      final layer = p.source;
      final c = p.component;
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
    for (run in ResolvedFraming(plan.building).walls) {
      for (p in run.sheathing) {
        if (p.source?.id == id) sum += p.area() / 1e6;
      }
    }
    return sum;
  }
  final before = HouseFiles.load("housing-t2.hxon");
  final after = house(change).unwrap();
  for (id in ["cb1", "cb2", "cb3", "cb4"]) Expect.that(Math.abs(area(before, id) - area(after, id)) < 1e-6);
}

@:test function panelWeightCountsOnlyWorkshopLayers():Void {
  final bare = panels(HouseFiles.load("housing-t2.hxon"));
  for (p in bare) Expect.equal(p.layers, 0.0);
  final split = panels(house(change).unwrap());
  for (p in split) Expect.equal(p.layers > 0, p.run.wall.assembly.id == "c2");
  final trial = split.find(p -> p.run.wall.openings.exists(o -> o.id == "w_b1"))
    ?? throw Exception("Missing bedroom 1 north panel");
  final lined = trial.run.sheathing.filter(p -> p.inWorkshop());
  Expect.that(Math.abs(trial.steel - (bare.find(p -> p.id == trial.id)?.steel ?? 0)) < 1e-9);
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
  rejects('set "d_entry" { fitted = "workshop" }', 'set "d_entry" { fitted = "shed" }',
    '"shed" is not allowed, expected one of "site", "workshop"');
}

@:test function insideStaysOpenAtFixings():Void {
  for (run in ResolvedFraming(house(change).unwrap().building).walls) {
    for (p in run.sheathing) {
      final layer = p.source;
      final c = p.component;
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
}

@:test function workshopWindowsAddWeight():Void {
  final split = panels(house(change).unwrap());
  final trial = split.find(p -> p.run.wall.openings.exists(o -> o.id == "w_b1"))
    ?? throw Exception("Missing bedroom 1 north panel");
  Expect.that(Math.abs(trial.glazing - 1.2 * 1.4 * ShopPanel.openingWeight) < 1e-9);
  final garden = split.find(p -> p.id == "fd1") ?? throw Exception("Missing garden panel");
  Expect.equal(garden.glazing, 0.0);
}

@:test function everyWallDeviceBelongsToAPanel():Void {
  final plan = house(change).unwrap();
  final cables = CableRun.all(plan, panels(plan));
  Expect.that(cables.length >= 15);
  final hanging = cables.filter(c -> c.panel == null);
  Expect.equal(hanging.exists(c -> c.device.z < 2800 && c.device.device != "street-entry"), false);
}

@:test function workshopBoardReachesTheCeiling():Void {
  final plan = house(change).unwrap();
  final ext = plan.building.storeys[0].walls.find(w -> w.assembly.id == "c2");
  final lining = ext?.assembly?.layers?.find(l -> l.id == "cb1");
  for (parts in plan.building.roomCeilings) Expect.equal(parts[0].bottom, lining?.workshopTop ?? 0);
}

@:test function panelHouseHasNoServiceClashes():Void
  Expect.equal([for (c in ServiceReview.clashes(house(change).unwrap()).unwrap()) '${c.run} ${c.other}'].join(", "),
    "");

@:test function oneBedroomHouseUsesTheSamePanelSettings():Void {
  final plan = HouseFiles.load("housing-t1-panels.hxon");
  Expect.equal(plan.label, "Casa Pátio T1 · Workshop wall panels");
  final split = panels(plan);
  Expect.equal(split.length, 19);
  for (p in split) {
    Expect.that(carried(p) != "OVERSIZE");
    Expect.equal(p.layers > 0, p.run.wall.assembly.id == "c2");
  }
  Expect.equal(ConnectionAudit(ResolvedFraming(plan.building)).errors, 0);
  Expect.equal(ServiceReview.clashes(plan).unwrap().length, 0);
}

function waterFrameHouse(?replaceFrom:String, ?replaceTo:String):Result<Plan, String> {
  final base = HouseFiles.source("housing-t2.hxon");
  final split = base.splitOnceLast("}") ?? throw Exception("Expected closing brace");
  var extra =
    '
  wall "Bath N frame host" #w_sf_bath { owner = #a4 face = "north" steelRoofHead = false }
  wall "Laun N frame host" #w_sf_laun { owner = #a5 face = "north" steelRoofHead = false }
  serviceFrame "Bathroom water frame" #fd10 {
    wall = #w_sf_bath
    along = 159mm
    width = 1882mm
    depth = 150mm
    height = 1450mm
    rails = [1100mm]
  }
  serviceFrame "Laundry water frame" #fd11 {
    wall = #w_sf_laun
    along = 59mm
    width = 1382mm
    depth = 150mm
    height = 1450mm
    spacing = 700mm
    rails = [1000mm]
  }
';
  if (replaceFrom != null && replaceTo != null) {
    Expect.that(extra.contains(replaceFrom));
    extra = extra.replace(replaceFrom, replaceTo);
  }
  return FramingPipeline.load(split.before + extra + "}\n", extensions: MepAuthoring.extensions());
}

@:test function waterFramesHoldThePipes():Void {
  final plan = waterFrameHouse().unwrap();
  final frames = ServiceFrameSteel.resolve(plan.building);
  Expect.equal(frames.length, 2);
  for (steel in frames) {
    final s = steel.spec;
    _ = WorkshopFrame(plan, steel);
    for (p in steel.parts) {
      final box = ServiceFrameSteel.box(p);
      Expect.that(Math.abs(box.low[1] - s.y) < 0.001 && Math.abs(box.size[1] - 41) < 0.001);
      Expect.that(box.low[0] >= s.x - 0.001 && box.low[0] + box.size[0] <= s.x + s.width + 0.001);
      Expect.that(box.low[2] >= -0.001 && box.low[2] + box.size[2] <= s.height + 0.001);
    }
  }
}

@:test function framesAreChecked():Void {
  function rejects(from:String, to:String, reason:String):Void {
    switch waterFrameHouse(from, to) {
      case Ok(_): Expect.that(false);
      case Err(error): Expect.that(error.contains(reason));
    }
  }
  rejects("rails = [1100mm]", "rails = [1400mm]", "overlap or are out of order");
  rejects("rails = [1100mm]", 'rails = [1100mm] profile = "C1"', "Unknown stud profile");
}
