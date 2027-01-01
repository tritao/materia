package materia.framing.authoring;

import materia.arch.BuildingExtension;
import materia.arch.BuildingSheetInput.ViewportInput;
import materia.arch.FramingExtension;
import materia.arch.FramingExtension.FloorProfileSpec;
import materia.arch.Plan;
import materia.arch.ServiceReview.ServiceClash;
import materia.bim.core.Assembly;
import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Opening;
import materia.bim.core.OrientedBox as Box;
import materia.bim.core.Slab;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallFastening;
import materia.drawing.Sheet.Viewport;
import materia.framing.BaseAnchor;
import materia.framing.EaveBearing;
import materia.framing.FloorAnchor;
import materia.framing.FloorFraming;
import materia.framing.LatticeJoist;
import materia.framing.OpeningInstallation;
import materia.framing.OrientedBox;
import materia.framing.ResolvedFraming;
import materia.framing.ServiceFrameSteel;
import materia.framing.SteelAssembly;
import materia.framing.SteelFraming;
import materia.framing.SteelPreset;
import materia.framing.SteelRoofHead;
import materia.framing.WallFasteners;

/** Explicit structural framing implementation of `materia.arch.FramingExtension`. */
class FramingAuthoring implements FramingExtension {
  static final shared:FramingExtension = FramingAuthoring();

  /** Returns the stateless structural framing extension to pass explicitly to `materia.arch` entrypoints. */
  public static function extension():FramingExtension return shared;

  /** Returns the framing extension wrapped as a `BuildingExtension` list for `Plan.load`. */
  public static function extensions():Array<BuildingExtension> return [shared];

  public function new() {}

  public function id():String return "framing";

  public function customViewport(plan:Plan, view:ViewportInput):Null<Viewport>
    return serviceFrameViewport(plan, view);

  public function isLatticePattern(name:String):Bool return LatticeJoist.patterns().contains(name);

  public function floorProfile(name:String):Null<FloorProfileSpec> {
    final system = SteelPreset.floors().find(p -> p.profile == name);
    return system == null ? null : FloorProfileSpec(system.web, system.flange);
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
        ResolvedFraming(building);
      } catch (error:Exception) return Err(error.message);
      return Ok();
    }
    for (storey in building.storeys) {
      for (wall in storey.walls) {
        if (wall.steelRoofHead) {
          try {
            final head = SteelRoofHead.resolve(building, wall, storey);
            SteelFraming.machining(wall, storey, head:);
          } catch (error:Exception) return Err(error.message);
        }
      }
    }
    return Ok();
  }

  public function canJoinWalls(left:Wall, right:Wall):Result<Void, String> {
    if (left.assembly.wallContribution == SteelFraming.ID
      && (SteelFraming.preset(left).profile != SteelFraming.preset(right).profile
      || SteelFraming.track(left).profile != SteelFraming.track(right).profile)) {
      return Err("Match the stud and track profiles before joining");
    }
    return Ok();
  }

  public function collectServiceClashes(building:Building, boxes:Array<Box>, clashes:Array<ServiceClash>):Void {
    final frame = ResolvedFraming(building);
    for (box in OrientedBox.steel(frame)) boxes.push(box);
    for (box in OrientedBox.anchors(frame)) boxes.push(box);
    for (made in frame.serviceFrames) {
      for (p in made.parts) {
        final box = ServiceFrameSteel.box(p);
        boxes.push(Box.aligned(p.id, box.low, box.size));
      }
    }
    // A box has to fit between the wall members. Braces are measured along their centre line.
    for (run in frame.walls) {
      for (box in frame.building.serviceBoxes) {
        if (run.storey.id != box.level) continue;
        final wall = run.wall;
        final vertical = wall.vertical;
        // Offsets run along the left normal, which points west on a vertical wall.
        final near = (vertical ? wall.x - box.x - box.width : box.y - wall.y) * 1.0;
        final reach = near + (vertical ? box.width : box.depth);
        final start = (vertical ? box.y - wall.y : box.x - wall.x) * 1.0 - wall.startTrim;
        final end = start + (vertical ? box.depth : box.width);
        final low = box.z - run.storey.elevation * 1.0;
        final high = low + box.height;
        for (entry in run.schedule) {
          final m = entry.member;
          final c = m.component;
          if (c.offset - c.depth / 2 >= reach || c.offset + c.depth / 2 <= near) continue;
          var overlap = 0.0;
          if (m.braceRise == 0) {
            overlap = Math.min(Math.min(end, c.along + c.width) - Math.max(start, c.along),
              Math.min(high, c.base + c.height) - Math.max(low, c.base));
          }
          else {
            for (i in 0...101) {
              final x = m.centerX() + m.braceRun() * (i / 100 - 0.5);
              final z = m.centerZ() + m.braceRise * (i / 100 - 0.5);
              overlap = Math.max(overlap,
                c.width / 2 - Math.max(Math.max(start - x, x - end), Math.max(low - z, z - high)));
            }
          }
          if (overlap > 0.001) {
            clashes.push(ServiceClash(box.id, 0, wall.id + "/" + c.id,
              overlap.roundTo(3)));
          }
        }
      }
    }
  }

  public function serviceFrameViewport(plan:Plan, view:ViewportInput):Null<Viewport> {
    final steel = ServiceFrameSteel.resolve(plan.building).find(f -> f.spec.id == view.view);
    return steel == null ? null : WorkshopFrame(plan, steel).drawing(view);
  }
}
