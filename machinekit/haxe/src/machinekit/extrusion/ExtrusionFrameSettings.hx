package machinekit.extrusion;

import cadkit.parametric.Document;
import cadkit.parametric.TypedProperty;
import machinekit.document.MachineKitRecipes;

/** Versioned whole-frame parameters stored beside component recipes. */
class ExtrusionFrameSettings {
  public static inline var KEY = "machinekit.extrusion.frame-settings";

  public static function encode(frame:ExtrusionFrameBuilder):String return materia.project.CanonicalJson.write({
    version: 1,
    profile: frame.profile,
    width: frame.width,
    depth: frame.depth,
    height: frame.height
  });

  public static function decode(text:String):ExtrusionFrameBuilder {
    var value:Dynamic = cadkit.parametric.DocumentCodec.parseJson(text);
    if (value == null || Reflect.field(value, "version") != 1 || !Std.isOfType(Reflect.field(value, "profile"), String))
      throw "Invalid frame settings";
    var numbers:Array<Float> = [];
    for (name in ["width", "depth", "height"]) {
      var number:Dynamic = Reflect.field(value, name);
      if (!Std.isOfType(number, Float) && !Std.isOfType(number, Int)) throw "Invalid frame dimension: " + name;
      numbers.push(number);
    }
    return new ExtrusionFrameBuilder(Reflect.field(value, "profile"), numbers[0], numbers[1], numbers[2]);
  }

  public static function write(document:Document, frame:ExtrusionFrameBuilder):Void {
    var element = document.createObject("Rectangular frame settings");
    element.setProperty(TypedProperty.text(KEY, encode(frame)));
  }

  public static function read(document:Document, legacy:Bool = false):Null<ExtrusionFrameBuilder> {
    for (element in document.allElements()) {
      var property = element.property(KEY);
      if (property != null) return decode(cast property.value);
    }
    if (!legacy) return null;
    // Earlier rectangular-frame artifacts have stable occurrence names, but no settings object.
    var members:Map<String, ExtrusionMember> = [];
    var instances = 0;
    for (element in document.allElements()) if (element.kind == "instance") {
      instances++;
      var part = MachineKitRecipes.component(cast element);
      if (Std.isOfType(part, ExtrusionMember)) members.set(element.name, cast part);
    }
    if (instances != 100 || !members.exists("post-0-0") || !members.exists("rail-0-0-0")
      || !members.exists("rail-0-1-0")) return null;
    var post = members.get("post-0-0"), across = members.get("rail-0-0-0"), deep = members.get("rail-0-1-0");
    var profile = post.section.spec.designation, g = post.section.series.grid;
    for (member in members) if (member.section.spec.designation != profile) return null;
    return new ExtrusionFrameBuilder(profile, across.length + 2 * g, deep.length + 2 * g, post.length);
  }
}
