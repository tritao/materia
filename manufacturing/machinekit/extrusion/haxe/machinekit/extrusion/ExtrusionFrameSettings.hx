package machinekit.extrusion;

import cadkit.parametric.Document;
import cadkit.parametric.TypedProperty;
import machinekit.document.MachineKitRecipes;
import materia.project.JsonText;

/** Versioned whole-frame parameters stored beside component recipes. */
class ExtrusionFrameSettings {
  public static inline final KEY = "machinekit.extrusion.frame-settings";

  public static function encode(frame:ExtrusionFrameBuilder):String return materia.project.CanonicalJson.write({
    version: 1,
    profile: frame.profile,
    width: frame.width,
    depth: frame.depth,
    height: frame.height
  });

  public static function decode(text:String):ExtrusionFrameBuilder {
    var value = JsonText.parse(text, "frame settings").asObject();
    var profile = value?.string("profile");
    if (value == null || value.int("version") != 1 || profile == null) throw "Invalid frame settings";
    var numbers:Array<Float> = [];
    for (name in ["width", "depth", "height"]) {
      var number = value.number(name);
      if (number == null) throw "Invalid frame dimension: " + name;
      numbers.push(number);
    }
    return new ExtrusionFrameBuilder(profile, numbers[0], numbers[1], numbers[2]);
  }

  public static function write(document:Document, frame:ExtrusionFrameBuilder):Void {
    var element = document.createObject("Rectangular frame settings");
    element.setProperty(TypedProperty.text(KEY, encode(frame)));
  }

  public static function read(document:Document, legacy:Bool = false):Null<ExtrusionFrameBuilder> {
    for (element in document.allElements()) {
      var property = element.property(KEY);
      if (property != null) return decode(property.value.asString());
    }
    if (!legacy) return null;
    // Earlier rectangular-frame artifacts have stable occurrence names, but no settings object.
    var members:Map<String, ExtrusionMember> = [];
    var instances = 0;
    for (element in document.allElements()) {
      if (element is cadkit.parametric.InstanceElement) {
        instances++;
        var part = MachineKitRecipes.component(element);
        if (part is ExtrusionMember) members.set(element.name, part);
      }
    }
    if (instances != 100 || !members.exists("post-0-0") || !members.exists("rail-0-0-0")
      || !members.exists("rail-0-1-0")) {
      return null;
    }
    var post = members.get("post-0-0"), across = members.get("rail-0-0-0"), deep = members.get("rail-0-1-0");
    var profile = post.section.spec.designation, g = post.section.series.grid;
    for (member in members) {
      if (member.section.spec.designation != profile) return null;
    }
    return new ExtrusionFrameBuilder(profile, across.length + 2 * g, deep.length + 2 * g, post.length);
  }
}
