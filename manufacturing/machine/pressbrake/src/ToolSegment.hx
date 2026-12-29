package materia.machine.pressbrake;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.WallOutline;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.spatial.Vec2;
import std.thread.Once;

/** One standard-length tooling part. Its CAD frame runs from x=0 to x=length along the bed. */
class ToolSegment extends MachineComponent {
  public final horn:Null<ToolHorn>;
  final catalogueProfile:Null<String>;
  static final recipe = Once<ComponentType>();

  public static function standardLengths():Array<Float> return [10, 15, 20, 40, 50, 100, 200, 300];

  public function new(public final profile:ToolProfile, public final length:Float, ?horn:ToolHorn) {
    if (profile == null) throw "Tool segment needs a profile";
    var standard = false;
    for (value in standardLengths()) {
      if (length == value) standard = true;
    }
    if (!standard) throw "Tool segment length is outside the standard set";
    if (horn != null) {
      switch profile {
        case Punch(p):
          if (!(horn.reliefLength < length) || !(horn.remainingHeight > p.tipRadius && horn.remainingHeight
            < p.height)) {
            throw "Tool horn must retain its nose and leave an unrelieved mounting length";
          }
        case _:
          throw "End horns are supported on punch segments";
      }
    }
    final profileId = ToolProfiles.identity(profile);
    final hornId = horn
      == null ? "" : '-${horn.end}-${Dimension.format(horn.reliefLength)}x${Dimension.format(horn.remainingHeight)}';
    super('TOOL-$profileId-${Dimension.format(length)}$hornId', "Reference press-brake tooling segment", "steel", true);
    catalogueProfile = ToolProfiles.catalogueId(profile);
    this.horn = horn;
    if (catalogueProfile == null) addFacet(materia.machine.component.ProcurementIntent(NotSupplied));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    // Reuse the planner's conservative sections so physics retains the die groove
    // and punch relief. Coordinates stay in the component's local CAD frame.
    final hulls:Array<Array<Float>> = [];
    for (prism in collisionPrisms(0.01)) {
      final hull:Array<Float> = [];
      for (x in [prism.start, prism.end]) {
        for (point in prism.section.points()) {
          hull.push(x);
          hull.push(point.y);
          hull.push(point.z);
        }
      }
      hulls.push(hull);
    }
    addFacet(CollisionHullFacet(hulls));
    final height = ToolProfiles.height(profile);
    final mountX = horn == null ? length / 2 : switch horn.end {
      case Left:
        (length + horn.reliefLength) / 2;
      case Right:
        (length - horn.reliefLength) / 2;
    };
    addConnector("mount", Mount, AssemblyFrames.axial(mountX, 0, ToolProfiles.isPunch(profile) ? height : -height));
    addConnector("contact", Face, AssemblyFrames.axial(length / 2, 0, 0));
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pressbrake.tool-segment", [
      ComponentRecipeSupport.choice("profile", ToolProfiles.catalogueIds(), ToolingCatalogue.straight().id),
      ComponentRecipeSupport.length("length", 100),
      ComponentRecipeSupport.choice("horn", ["None", "Left", "Right"], "None"),
      ComponentRecipeSupport.length("reliefLength", 20),
      ComponentRecipeSupport.length("remainingHeight", 25)
    ], values -> {
      final horn = switch values.token("horn") {
        case "None":
          null;
        case "Left":
          ToolHorn(Left, values.number("reliefLength"), values.number("remainingHeight"));
        case "Right":
          ToolHorn(Right, values.number("reliefLength"), values.number("remainingHeight"));
        case value:
          throw 'Unknown tool horn "$value"';
      };
      return ToolSegment(ToolProfiles.fromCatalogue(values.token("profile")), values.number("length"), horn);
    }).numbered(v -> {
      var profile = v.token("profile");
      if (profile.startsWith("reference-")) profile = profile.removePrefix("reference-");
      final horn = v.token("horn");
      final hornSide = horn == "Left" ? "L" : "R";
      final end = if (horn == "None") ""
        else '-$hornSide${Dimension.format(v.number("reliefLength"))}x${Dimension.format(v.number("remainingHeight"))}';
      return 'TOOL-${profile.toUpperCase()}-L${Dimension.format(v.number("length"))}$end';
    }).procured(_ -> NotSupplied));
  }

  override public function componentType():Null<ComponentType> return catalogueProfile == null ? null : recipeType();

  override public function values():ComponentValues {
    if (catalogueProfile == null) throw "Custom tooling section has no catalogue recipe";
    return ComponentValues().setToken("profile", catalogueProfile).setNumber("length", length).setToken("horn",
      horn == null ? "None" : '${horn.end}').setNumber("reliefLength",
      horn?.reliefLength ?? 20).setNumber("remainingHeight",
      horn?.remainingHeight ?? 25).setToken("material",
      materialSpec());
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = b.label(ToolProfiles.record(b, profile, length), "Section");
    if (horn == null) return body;
    final section = switch profile {
      case Punch(p):
        p.upperSection.points();
      case _:
        throw "Tool horn needs a punch profile";
    };
    var minimum = section[0].y;
    var maximum = section[0].y;
    for (point in section) {
      minimum = Math.min(minimum, point.y);
      maximum = Math.max(maximum, point.y);
    }
    final start = horn.end == Left ? 0 : length - horn.reliefLength;
    return b.label(b.cutAll(body, [
      b.boxBetween(start, start + horn.reliefLength, minimum - 1, maximum + 1, horn.remainingHeight,
        ToolProfiles.height(profile) + 1)
    ], ["Horn relief"]), "Relieved section");
  }

  /** Conservative convex tooling volumes, in this segment's CAD frame. */
  public function collisionPrisms(maximumError:Float):Array<ToolProfilePrism> {
    final section = ToolProfiles.collisionSection(profile, maximumError);
    final result:Array<ToolProfilePrism> = [];
    for (piece in section.convexPieces()) {
      if (horn == null) {
        result.push(ToolProfilePrism(ToolProfilePolygon(piece), 0, length));
      }
      else {
        final split = horn.end == Left ? horn.reliefLength : length - horn.reliefLength;
        result.push(ToolProfilePrism(ToolProfilePolygon(piece),
          horn.end == Left ? split : 0,
          horn.end == Left ? length : split));
        final clipped = ToolProfileClip.below(piece, horn.remainingHeight);
        if (clipped.length >= 3) {
          result.push(ToolProfilePrism(ToolProfilePolygon(clipped),
            horn.end == Left ? 0 : split,
            horn.end == Left ? split : length));
        }
      }
    }
    return result;
  }
  /** Exact rounded sections preserve the same end-horn relief for contact refinement. */
  public function contactPrisms():Array<ToolContactPrism> {
    final section = ToolProfiles.contactSection(profile);
    if (horn == null) return [ToolContactPrism(section, 0, length)];
    final split = horn.end == Left ? horn.reliefLength : length - horn.reliefLength;
    final result = [ToolContactPrism(section, horn.end == Left ? split : 0, horn.end == Left ? length : split)];
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    for (loop in section.loops()) {
      for (edge in loop) {
        for (point in edge.extrema()) {
          minY = Math.min(minY, point.x);
          maxY = Math.max(maxY, point.x);
          minZ = Math.min(minZ, point.y);
        }
      }
    }
    final clip = WallOutline.polygon([
      Vec2(minY - 1, minZ - 1),
      Vec2(maxY + 1, minZ - 1),
      Vec2(maxY + 1, horn.remainingHeight),
      Vec2(minY - 1, horn.remainingHeight)
    ]);
    for (part in OutlineBoolean.intersection(section, clip, "tool-horn")) {
      result.push(ToolContactPrism(part,
        horn.end == Left ? 0 : split,
        horn.end == Left ? split : length));
    }
    return result;
  }
}
