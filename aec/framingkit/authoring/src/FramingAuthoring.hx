package framingkit.authoring;

import archkit.BuildingInput.ViewportInput;
import archkit.FramingHooks;
import archkit.FramingHooks.FloorProfileSpec;
import archkit.FramingHooks.FramingExtension;
import archkit.Plan;
import archkit.ServiceReview.ServiceClash;
import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.OrientedBox as Box;
import bimkit.core.Slab;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.WallFastening;
import drawingkit.Sheet.Viewport;
import framingkit.BaseAnchor;
import framingkit.EaveBearing;
import framingkit.FloorAnchor;
import framingkit.FloorFraming;
import framingkit.LatticeJoist;
import framingkit.OpeningInstallation;
import framingkit.OrientedBox;
import framingkit.ResolvedFraming;
import framingkit.ServiceFrameSteel;
import framingkit.SteelAssembly;
import framingkit.SteelFraming;
import framingkit.SteelPreset;
import framingkit.SteelRoofHead;
import framingkit.WallFasteners;

/** Structural framing implementation of `archkit.FramingExtension`, registered automatically when
    `framingkit.authoring` is linked. */
class FramingAuthoring implements FramingExtension {
  static function __init__():Void register();

  public static function register():Void {
    if (FramingHooks.current() == null) FramingHooks.register(new FramingAuthoring());
  }

  public function new() {}

  public function isLatticePattern(name:String):Bool return LatticeJoist.patterns().contains(name);

  public function floorProfile(name:String):Null<FloorProfileSpec> {
    final system = SteelPreset.floors().find(p -> p.profile == name);
    return system == null ? null : new FloorProfileSpec(system.web, system.flange);
  }

  public function floorBaseMinDepth():Float return BaseAnchor.drillDepth + 20;

  public function floorAnchorClearance():Float return FloorAnchor.clearance;

  public function eaveBearingClearance():Float return EaveBearing.clearance;

  public function floorFramingProblem(panel:Slab):Null<String> return FloorFraming.problem(panel);

  public function wallFasteningProblem(rule:WallFastening):String return WallFasteners.problem(rule);

  public function openingInstallationProblem(wall:Wall, opening:Opening):Null<String>
    return OpeningInstallation.problem(wall, opening);

  public function resolveSteelAssembly(id:String, label:String, name:String, core:Float):Result<Assembly, String>
    return SteelAssembly.resolve(id, label, name, core);

  public function customSteelAssembly(id:String, label:String, core:Float,
      layers:Array<Layer>):Result<Assembly, String>
    return SteelAssembly.custom(id, label, core, layers);

  public function validateSteelSystem(assembly:Assembly, profile:String, track:String,
      spacing:Int):Result<Void, String> {
    try {
      final section = SteelFraming.selectTrack(assembly.id, assembly, profile, track);
      if (spacing < 2 * section.flange) return Err('Stud spacing on #${assembly.id} must allow two flanges');
    } catch (error:Exception) return Err(error.message);
    return Ok();
  }

  public function validateWallSteel(wall:Wall, linked:Bool):Result<Void, String> {
    try {
      final section = SteelFraming.track(wall);
      if (wall.studSpacing < 2 * section.flange) return Err('Stud spacing on #${wall.id} must allow two flanges');
    } catch (error:Exception) return Err(error.message);
    return Ok();
  }

  public function validateWallOverrides(wall:Wall, storey:Storey):Result<Void, String> {
    try {
      SteelFraming.machining(wall, storey);
    } catch (error:Exception) return Err(error.message);
    return Ok();
  }

  public function validateServiceFrames(building:Building):Result<Void, String>
    return ServiceFrameSteel.check(building);

  public function validateBuilding(building:Building):Result<Void, String> {
    if (ResolvedFraming.requiresValidation(building)) {
      // Validate both halves of every connection before accepting the edit.
      try {
        new ResolvedFraming(building);
      } catch (error:Exception) return Err(error.message);
      return Ok();
    }
    for (storey in building.storeys) for (wall in storey.walls) if (wall.steelRoofHead) {
      try {
        final head = SteelRoofHead.resolve(building, wall, storey);
        SteelFraming.machining(wall, storey, head:);
      } catch (error:Exception) return Err(error.message);
    }
    return Ok();
  }

  public function canJoinWalls(left:Wall, right:Wall):Result<Void, String> {
    if (left.assembly.wallContribution == SteelFraming.ID
      && (SteelFraming.preset(left).profile != SteelFraming.preset(right).profile
      || SteelFraming.track(left).profile != SteelFraming.track(right).profile))
      return Err("Match the stud and track profiles before joining");
    return Ok();
  }

  public function collectServiceClashes(building:Building, boxes:Array<Box>, clashes:Array<ServiceClash>):Void {
    final frame = new ResolvedFraming(building);
    for (box in OrientedBox.steel(frame)) boxes.push(box);
    for (box in OrientedBox.anchors(frame)) boxes.push(box);
    for (made in frame.serviceFrames) for (p in made.parts) {
      final box = ServiceFrameSteel.box(p);
      boxes.push(Box.aligned(p.id, box.low, box.size));
    }
    // A box has to fit between the wall members. Braces are measured along their centre line.
    for (run in frame.walls) for (box in frame.building.serviceBoxes) {
      if (run.storey.id != box.level) continue;
      final wall = run.wall, vertical = wall.vertical;
      // Offsets run along the left normal, which points west on a vertical wall.
      final near = (vertical ? wall.x - box.x - box.width : box.y - wall.y) * 1.0;
      final reach = near + (vertical ? box.width : box.depth);
      final start = (vertical ? box.y - wall.y : box.x - wall.x) * 1.0 - wall.startTrim;
      final end = start + (vertical ? box.depth : box.width);
      final low = box.z - run.storey.elevation * 1.0, high = low + box.height;
      for (entry in run.schedule) {
        final m = entry.member, c = m.component;
        if (c.offset - c.depth / 2 >= reach || c.offset + c.depth / 2 <= near) continue;
        var overlap = 0.0;
        if (m.braceRise == 0) overlap = Math.min(Math.min(end, c.along + c.width) - Math.max(start, c.along),
          Math.min(high, c.base + c.height) - Math.max(low, c.base));
        else for (i in 0...101) {
          final x = m.centerX() + m.braceRun() * (i / 100 - 0.5), z = m.centerZ() + m.braceRise * (i / 100 - 0.5);
          overlap = Math.max(overlap,
            c.width / 2 - Math.max(Math.max(start - x, x - end), Math.max(low - z, z - high)));
        }
        if (overlap > 0.001) clashes.push(new ServiceClash(box.id, 0, wall.id + "/" + c.id,
          Math.round(overlap * 1000) / 1000));
      }
    }
  }

  public function serviceFrameViewport(plan:Plan, view:ViewportInput):Null<Viewport> {
    final steel = ServiceFrameSteel.resolve(plan.building).find(f -> f.spec.id == view.view);
    return steel == null ? null : new WorkshopFrame(plan, steel).drawing(view);
  }
}
