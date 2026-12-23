import cadkit.modeling.Vector;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchBuilder;
import cadkit.sketch.SketchRegion;
import std.collections.ReadonlyArray;

/**
	a feature that takes chosen regions of a sketch, so curves may overlap. The choice is an
	undoable document change, survives a save, follows dimension edits by region name, and says clearly when a region it names
	has gone.
*/
class SketchRegionSelectionSmoke {
  static final LENS:Float = 2 * 25 * Math.acos(0.6) - 3 * Math.sqrt(100 - 36);

  public static function run():Void {
    overlappingCircles();
    followsEdits();
    goneRegions();
    holesAndDefault();
  }

  /** Two circles of radius 5 whose centres are `gap` apart, the centres fixed and the gap a dimension. */
  static function circles(gap:Float):ConstrainedSketch {
    var s = new SketchBuilder();
    var a = s.point(0, 0, "ca"), b = s.point(gap, 0, "cb");
    var ra = s.circle(a, 5, "ra"), rb = s.circle(b, 5, "rb");
    s.fix(a).horizontalDistance(a, b, gap, "gap").verticalDistance(a, b, 0, "level").radius(ra, 5,
      "radius-a").radius(rb, 5, "radius-b");
    return s.sketch();
  }

  static function volume(document:Document):Float {
    document.recompute();
    return document.result().volume();
  }

  static function names(regions:ReadonlyArray<SketchRegion>, filledOnly:Bool, lensOnly:Bool):Array<String> {
    var result:Array<String> = [];
    for (region in regions)
      if ((!filledOnly || region.filled()) && (!lensOnly || !region.filled()))
        result.push(region.name);
    return result;
  }

  static function overlappingCircles():Void {
    var document = new Document();
    var feature = document.add(new ConstrainedSketchFeature(circles(6)));
    var extrusion = document.add(ExtrudeFeature.along(feature, 2, Vector.Z()));
    document.setOutput(extrusion);
    // The default takes closed loops and refuses curves that overlap.
    var refused = false;
    try document.recompute() catch (_:Exception) refused = true;
    expect(refused, "overlapping circles are an error by default");
    feature.selectRegions(names(feature.availableRegions(), false, true));
    near(volume(document), LENS * 2, "the lens, extruded", 1e-4);
    var chosen:Array<String> = feature.selectedRegions() ?? throw new Exception("Missing chosen regions");
    expect(chosen.length == 1, "one region chosen");

    // Choosing the crescents instead is one undoable change.
    var all = feature.availableRegions();
    expect(all.length == 3, "three regions to choose from");
    feature.selectRegions(names(all, true, false));
    near(volume(document), (50 * Math.PI - 2 * LENS) * 2, "the two crescents", 1e-4);
    expect(document.undo(), "undo");
    near(volume(document), LENS * 2, "back to the lens", 1e-4);
    expect(document.redo(), "redo");
    near(volume(document), (50 * Math.PI - 2 * LENS) * 2, "and the crescents again", 1e-4);
    feature.selectRegions(null);
    expect(feature.selectedRegions() == null, "null is the default again");

    // The choice is saved and loaded.
    feature.selectRegions(names(all, false, true));
    var text = DocumentCodec.encode(document);
    var reloaded = DocumentCodec.decode(text);
    var loaded = cast(reloaded.featureAt(0), ConstrainedSketchFeature);
    var savedNames:Array<String> = loaded.selectedRegions() ?? throw new Exception("Missing saved regions"),
      currentNames:Array<String> = feature.selectedRegions() ?? throw new Exception("Missing current regions");
    expect(savedNames.join(",") == currentNames.join(","), "the regions survive a save");
    near(volume(reloaded), LENS * 2, "and rebuild the same solid", 1e-4);
    expect(DocumentCodec.encode(reloaded) == text, "re-encoding is unchanged");
    reloaded.close();
    document.close();
  }

  static function followsEdits():Void {
    var document = new Document();
    var feature = document.add(new ConstrainedSketchFeature(circles(6)));
    var gap = document.defineParameter("gap", 6);
    gap.bind(feature.dimension("gap"));
    var extrusion = document.add(ExtrudeFeature.along(feature, 1, Vector.Z()));
    document.setOutput(extrusion);
    var lensName = [for (region in feature.availableRegions()) if (!region.filled()) region.name];
    expect(lensName.length == 1, "the lens is the one unfilled region: " + lensName.join(","));
    feature.selectRegions(lensName);
    near(volume(document), LENS, "the lens at a gap of 6", 1e-4);
    // A larger gap makes a thinner lens, with the same name.
    gap.set(8);
    var thinner = 2 * 25 * Math.acos(0.8) - 4 * Math.sqrt(100 - 64);
    near(volume(document), thinner, "the lens at a gap of 8, found by its name", 1e-4);
    var kept:Array<String> = feature.selectedRegions() ?? throw new Exception("Missing kept part");
    expect(kept.join(",") == lensName.join(","), "the choice did not change");
    document.close();
  }

  static function goneRegions():Void {
    var document = new Document();
    var feature = document.add(new ConstrainedSketchFeature(circles(6)));
    var gap = document.defineParameter("gap", 6);
    gap.bind(feature.dimension("gap"));
    var extrusion = document.add(ExtrudeFeature.along(feature, 1, Vector.Z()));
    document.setOutput(extrusion);
    var lensName = [for (region in feature.availableRegions()) if (!region.filled()) region.name];
    feature.selectRegions(lensName);
    near(volume(document), LENS, "the lens", 1e-4);
    // Pull the circles apart until they no longer meet: the lens is gone, and the error says what is left.
    gap.set(12);
    var message = "";
    try document.recompute() catch (error:Exception) message = '$error';
    expect(message.indexOf("no longer exists") >= 0 && message.indexOf(lensName[0]) >= 0,
      "a vanished region is reported by name: " + message);
    expect(message.indexOf("the sketch has") >= 0, "with the regions it has now: " + message);
    gap.set(6);
    near(volume(document), LENS, "bringing them back brings the lens back", 1e-4);
    document.close();
  }

  static function holesAndDefault():Void {
    // Without a choice, a box with a hole still works as it always did.
    var s = new SketchBuilder();
    s.rectangle(0, 0, 10, 10);
    var hub = s.point(5, 5);
    s.circle(hub, 2, "hole");
    var document = new Document();
    var feature = document.add(new ConstrainedSketchFeature(s.sketch()));
    var extrusion = document.add(ExtrudeFeature.along(feature, 3, Vector.Z()));
    document.setOutput(extrusion);
    near(volume(document), (100 - 4 * Math.PI) * 3, "the default: the box with its hole", 1e-6);
    expect(DocumentCodec.encode(document).indexOf('"regions"') < 0, "no choice, no field in the saved text");
    // And choosing every region makes the plain box.
    feature.selectRegions([for (region in feature.availableRegions()) region.name]);
    near(volume(document), 100 * 3, "all regions together are the whole box", 1e-6);
    document.close();
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchRegionSelectionSmoke: " + message;
  }
}
