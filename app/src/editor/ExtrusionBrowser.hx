package app.editor;

import app.EditorScene;
import cadkit.Mesh;
import machinekit.extrusion.ExtrusionAccessory;
import machinekit.extrusion.ExtrusionLibrary;
import machinekit.extrusion.ExtrusionLibrary.ExtrusionLibraryEntry;
import machinekit.extrusion.ExtrusionMount;
import machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate;
import std.Observable;

/** Retained browser state; geometry is generated once per selected part and applied cut length. */
class ExtrusionBrowser implements Observable {
  public var query:String = "";
  public var series:String = "";
  public var kind:String = "";
  public var selectedId:String = "profile:I5-1x1";
  public var lengthText:String = "100";
  public var error:Null<String>;
  public private(set) var last:Null<{id:String, length:Float, mate:Null<ExtrusionSlotMate>}>;
  public var motedisEnabled:Bool = false;
  public var motedisQuery:String = "";
  public var motedisCategory:String = "";
  public var motedisSelected:String = "";
  public var motedisLimit:Int = 50;
  public var scheduleEnabled:Bool = false;
  public var stockLengths:String = "6000";
  public var sawKerf:String = "3";
  public var reusableMinimum:String = "100";
  public var stockOffcuts:String = "";
  public var frameEnabled:Bool = false;
  public var frameProfile:String = "I5-1x1";
  public var frameWidth:String = "400";
  public var frameDepth:String = "300";
  public var frameHeight:String = "300";
  public var mountEnabled:Bool = false;
  public var mountExistingId:String = "";
  var existingAccessory:Null<ExtrusionAccessory>;
  public var mountTarget:String = "";
  public var mountFace:Int = 0;
  public var mountEnd:Int = 0;
  public var mountSlot:Int = 0;
  public var mountDistance:String = "50";
  public var picking:Bool = false;
  public final entries:Array<ExtrusionLibraryEntry>;
  @:unobservable var previewKey:String = "";
  @:unobservable var previewMesh:Null<Mesh>;
  /** Why the geometry for `previewKey` could not be built. It is kept, so that every rebuild reports it again. */
  @:unobservable var previewFailure:Null<String>;
  /** A typed length or position that the preview does not show yet: building geometry waits for `applyPreview`. */
  public var previewPending:Bool = false;
  /** The failed Motedis catalog action, by its key, and why. */
  public var motedisError:Null<{action:String, message:String}>;

  public function new() entries = ExtrusionLibrary.search();

  static function isUnsignedDecimal(text:String, allowExponent:Bool):Bool {
    if (text.length == 0) return false;
    var index = 0, digits = 0;
    while (index < text.length) {
      var code = text.charCodeAt(index);
      if (code >= "0".code && code <= "9".code) {
        digits++;
        index++;
      } else break;
    }
    if (index < text.length && text.charCodeAt(index) == ".".code) {
      index++;
      while (index < text.length) {
        var code = text.charCodeAt(index);
        if (code >= "0".code && code <= "9".code) {
          digits++;
          index++;
        } else break;
      }
    }
    if (digits == 0) return false;
    if (index == text.length) return true;
    if (!allowExponent) return false;
    var exp = text.charCodeAt(index);
    if (exp != "e".code && exp != "E".code) return false;
    index++;
    if (index < text.length) {
      var sign = text.charCodeAt(index);
      if (sign == "+".code || sign == "-".code) index++;
    }
    var expDigits = 0;
    while (index < text.length) {
      var code = text.charCodeAt(index);
      if (code >= "0".code && code <= "9".code) {
        expDigits++;
        index++;
      } else return false;
    }
    return expDigits > 0;
  }

  static function isUnsignedInteger(text:String):Bool {
    if (text.length == 0) return false;
    for (i in 0...text.length) {
      var code = text.charCodeAt(i);
      if (code < "0".code || code > "9".code) return false;
    }
    return true;
  }

  static function splitWords(text:String):Array<String> {
    var trimmed = text.trim().toLowerCase();
    if (trimmed.length == 0) return [];
    var result:Array<String> = [];
    var start = -1;
    for (i in 0...trimmed.length) {
      var code = trimmed.charCodeAt(i);
      var space = code == 32 || code == 9 || code == 10 || code == 13;
      if (space) {
        if (start >= 0) {
          result.push(trimmed.substring(start, i));
          start = -1;
        }
      } else if (start < 0) start = i;
    }
    if (start >= 0) result.push(trimmed.substring(start));
    return result;
  }

  /** Mount targets and imported component proxies belong to one document generation. */
  public function clearDocumentContext():Void {
    mountEnabled = false;
    mountExistingId = "";
    existingAccessory = null;
    mountTarget = "";
    picking = false;
    previewKey = "";
    previewMesh = null;
    previewFailure = null;
    previewPending = false;
    error = null;
    motedisError = null;
    var previous = last;
    if (previous != null) last = {id: previous.id, length: previous.length, mate: null};
  }

  public function loadFrame(frame:machinekit.extrusion.ExtrusionFrameBuilder):Void {
    frameProfile = frame.profile;
    frameWidth = '${frame.width}';
    frameDepth = '${frame.depth}';
    frameHeight = '${frame.height}';
    error = null;
  }

  public function frame():machinekit.extrusion.ExtrusionFrameBuilder {
    var numbers:Array<Float> = [];
    for (text in [frameWidth, frameDepth, frameHeight]) {
      if (!isUnsignedDecimal(text.trim(), false)) throw "Enter frame dimensions in mm";
      numbers.push(Float.parse(text.trim()).unwrapOr(Math.NaN));
    }
    return new machinekit.extrusion.ExtrusionFrameBuilder(frameProfile, numbers[0], numbers[1], numbers[2]);
  }

  public function stockPlan(schedule:machinekit.extrusion.ExtrusionSchedule):machinekit.extrusion.ExtrusionStockPlan {
    function number(text:String):Float {
      if (!isUnsignedDecimal(text.trim(), false)) throw "Enter stock dimensions in mm";
      var result = Float.parse(text.trim()).unwrapOr(Math.NaN);
      if (!Math.isFinite(result)) throw "Stock dimensions must be finite";
      return result;
    }
    var stocks = [for (text in stockLengths.split(",")) number(text)];
    var offcuts:Array<machinekit.extrusion.ExtrusionStockPlan.ExtrusionOffcut> = [];
    if (stockOffcuts.trim() != "") for (record in stockOffcuts.split(";")) {
      var fields = record.split(":");
      if (fields.length != 3 || !isUnsignedInteger(fields[2].trim()))
        throw "Offcuts: profile:length:quantity, separated by semicolons";
      var countValue = Float.parse(fields[2].trim().trim()).unwrapOr(Math.NaN);
      if (!Math.isFinite(countValue) || countValue < 1 || countValue > 100000)
        throw "Offcut quantities must be between 1 and 100000";
      var count = countValue.toInt();
      offcuts.push({profile: fields[0].trim(), length: number(fields[1]), quantity: count});
    }
    var profiles = [for (line in schedule.cutList()) line.profile];
    for (offcut in offcuts) if (profiles.indexOf(offcut.profile) < 0)
      throw "Offcut profile is not in this cut list: " + offcut.profile;
    return new machinekit.extrusion.ExtrusionStockPlan(schedule.cutList(), stocks, number(sawKerf),
      number(reusableMinimum), offcuts);
  }

  public function filtered():Array<ExtrusionLibraryEntry> {
    var words = splitWords(compactDimensions(query));
    return [for (entry in entries) if (matches(entry, words)) entry];
  }

  /** `query` with sizes such as "20 × 40", "20 X 40" and "20*40" written "20x40", as the catalog's titles have them. */
  static function compactDimensions(query:String):String {
    var result = "", index = 0;
    while (index < query.length) {
      var next = afterDimensionSign(query, index);
      result += next < 0 ? query.charAt(index) : "x";
      index = next < 0 ? index + 1 : next;
    }
    return result;
  }

  /** Where the second number starts when only a multiplication sign and spaces part it from one ending at `start`, or -1. */
  static function afterDimensionSign(text:String, start:Int):Int {
    if (start == 0 || !isDigit(text, start - 1)) return -1;
    var index = start;
    while (index < text.length && text.charAt(index) == " ") index++;
    if (index == text.length || "×xX*".indexOf(text.charAt(index)) < 0) return -1;
    index++;
    while (index < text.length && text.charAt(index) == " ") index++;
    return isDigit(text, index) ? index : -1;
  }

  static function isDigit(text:String, index:Int):Bool
    return index < text.length && "0123456789".indexOf(text.charAt(index)) >= 0;

  function matches(entry:ExtrusionLibraryEntry, words:Array<String>):Bool {
    if (series != "" && entry.series != series || kind != "" && entry.kind != kind) return false;
    var text = (entry.id + " " + entry.title + " " + (entry.series.charAt(0) == "I" ? "Type-I" : "Type-B")
      + " slot " + entry.series.substr(1)).toLowerCase();
    for (word in words) if (text.indexOf(word) < 0) return false;
    return true;
  }

  public static function label(entry:ExtrusionLibraryEntry):String {
    if (entry.kind == "profile" || entry.kind == "cap") {
      var spec = machinekit.extrusion.ExtrusionCatalog.catalog().get(entry.values.token("profile"));
      var grid = machinekit.extrusion.ExtrusionCatalog.series(spec.series).grid;
      var openCount = [for (face in 0...4) if ((spec.openFaces & (1 << face)) != 0) face].length;
      var variant = spec.openFaces == 15 ? "" : " · " + openCount + " open";
      var source = machinekit.extrusion.SupplierExtrusions.has(spec.designation)
        ? (entry.kind == "profile" ? " · Motedis CAD" : " · for Motedis") : "";
      return (entry.kind == "cap" ? "Cap · " : "") + (spec.columns * grid) + " × " + (spec.rows * grid)
        + " · " + spec.series + variant + source;
    }
    return entry.kind == "nut"
      ? "Nut " + entry.values.token("thread") + " · " + entry.series
      : "Bracket " + entry.values.token("width") + "× · " + entry.series;
  }

  public function selection():Null<ExtrusionLibraryEntry> {
    for (entry in filtered()) if (entry.id == selectedId) return entry;
    return null;
  }

  public function select(id:String):Void {
    selectedId = id;
    mountExistingId = "";
    existingAccessory = null;
    previewPending = false;
    error = null;
  }

  /** The typed cut length in mm. It may name its unit: mm, cm, m or in. */
  public function length():Float {
    var text = lengthText.trim().toLowerCase(), scale = 1.0;
    for (unit in [
      {suffix: "mm", scale: 1.0},
      {suffix: "cm", scale: 10.0},
      {suffix: "m", scale: 1000.0},
      {suffix: "in", scale: 25.4}
    ]) if (text.endsWith(unit.suffix)) {
      text = text.substring(0, text.length - unit.suffix.length).trim();
      scale = unit.scale;
      break;
    }
    if (!isUnsignedDecimal(text, true)) throw "Enter a positive cut length in mm";
    var value = Float.parse(text).unwrapOr(Math.NaN) * scale;
    if (!Math.isFinite(value) || value <= 0) throw "Enter a positive cut length in mm";
    return value;
  }

  public function useExisting(scene:EditorScene, id:String):Void {
    var model = scene.extrusionPlacement.model(id);
    if (model == null) throw "Select an extrusion accessory";
    var part = model.component();
    if (!(part is ExtrusionAccessory)) throw "Select an extrusion accessory";
    existingAccessory = part;
    mountExistingId = id;
    mountTarget = "";
    mountEnabled = true;
    previewPending = false;
    error = null;
  }

  public function accessory():ExtrusionAccessory {
    var existing = existingAccessory;
    if (mountExistingId != "" && existing != null) return existing;
    var selected = selection();
    if (selected == null || selected.kind != "nut" && selected.kind != "bracket" && selected.kind != "cap")
      throw "Choose a nut, bracket or end cap";
    return ExtrusionLibrary.component(selected.id) as? ExtrusionAccessory
      ?? throw new Exception("Choose a nut, bracket or end cap");
  }

  public function useTarget(scene:EditorScene, id:String):Void {
    mountTarget = "";
    previewPending = false;
    var target = scene.extrusionPlacement.target(id), part = accessory();
    if (target.member.section.series.id != part.series.id) throw "The profile and accessory use different series";
    if (part.kind == "cap") {
      var spec:ExtrusionSlotMate = {parent: id, face: 0, slot: 0, distance: 0, end: mountEnd};
      scene.extrusionPlacement.frame(part, spec);
      mountTarget = id;
      error = null;
      return;
    }
    var faces = [for (face in 0...4) if (target.member.section.isOpen(face)
      && target.member.section.slotCount(face) >= (part.kind == "bracket" ? part.units : 1)) face];
    if (faces.length == 0) throw "This profile has no compatible open face";
    mountTarget = id;
    mountFace = faces[0];
    mountSlot = 0;
    mountDistance = '${target.member.length / 2}';
    error = null;
  }

  public function pickTarget(scene:EditorScene, id:String, point:Array<Float>):Void {
    mountTarget = "";
    previewPending = false;
    var spec = scene.extrusionPlacement.pick(id, point, accessory());
    if (spec.end != null) mountEnd = spec.end;
    mountTarget = spec.parent;
    mountFace = spec.face;
    mountSlot = spec.slot;
    mountDistance = '${Math.round(spec.distance * 1000) / 1000}';
    error = null;
  }

  public function mountSpec(scene:EditorScene):ExtrusionSlotMate {
    if (accessory().kind == "cap") {
      var spec:ExtrusionSlotMate = {parent: mountTarget, face: 0, slot: 0, distance: 0, end: mountEnd};
      scene.extrusionPlacement.frame(accessory(), spec);
      return spec;
    }
    if (!isUnsignedDecimal(mountDistance.trim(), true))
      throw "Enter a distance from the profile start in mm";
    var spec:ExtrusionSlotMate = {
      parent: mountTarget,
      face: mountFace,
      slot: mountSlot,
      distance: Float.parse(mountDistance.trim()).unwrapOr(Math.NaN)
    };
    scene.extrusionPlacement.frame(accessory(), spec);
    return spec;
  }

  public function canInsert(?scene:EditorScene):Bool {
    if (mountEnabled) {
      if (scene == null) return false;
      try {
        mountSpec(scene);
        return true;
      } catch (_:Exception) return false;
    }
    var selected = selection();
    if (selected == null) return false;
    if (selected.kind != "profile") return true;
    try {
      length();
      return true;
    } catch (_:Exception) return false;
  }

  public function insert(scene:EditorScene, repeat:Bool = false):Bool {
    if (!repeat && mountEnabled && mountExistingId != "") {
      var id = mountExistingId;
      var changed = scene.mountExtrusion(id, mountSpec(scene));
      if (changed) {
        scene.select(id);
        mountEnabled = false;
        mountExistingId = "";
        existingAccessory = null;
        error = null;
      }
      return changed;
    }
    var id:String, cutLength:Float, mate:Null<ExtrusionSlotMate> = null;
    if (repeat) {
      var previous = last;
      if (previous == null) throw "Insert a library part before repeating it";
      id = previous.id;
      cutLength = previous.length;
      mate = previous.mate;
    } else {
      var selected = selection();
      if (selected == null) throw "Select a part from the results";
      id = selected.id;
      cutLength = selected.kind == "profile" ? length() : 100;
      if (mountEnabled) mate = mountSpec(scene);
    }
    var inserted = scene.insertExtrusion(id, cutLength, mate);
    if (inserted) {
      last = {id: id, length: cutLength, mate: mate};
      previewPending = false;
      error = null;
    }
    return inserted;
  }

  /** What "Repeat last" inserts. */
  public function lastLabel():Null<String> {
    var previous = last;
    if (previous == null) return null;
    for (entry in entries) if (entry.id == previous.id) return label(entry)
      + (entry.kind == "profile" ? " · " + Math.round(previous.length * 1000) / 1000 + " mm" : "")
      + (previous.mate == null ? "" : ", mounted at the same place");
    return previous.id;
  }

  /** Lets the preview follow the typed length or position, once that is valid. */
  public function applyPreview(?scene:EditorScene):Void {
    if (canInsert(scene)) previewPending = false;
  }

  /** The preview to show now. While typed input is pending it is the one already built, or its failure. */
  public function shownPreview(?scene:EditorScene):Null<Mesh> {
    if (!previewPending) return preview(scene);
    var failure = previewFailure;
    if (failure != null) throw failure;
    return previewMesh;
  }

  /** Builds geometry once for each key, and throws the same failure for as long as the key stays. */
  function built(key:String, build:Void->Mesh):Null<Mesh> {
    if (key != previewKey) {
      previewKey = key;
      previewMesh = null;
      previewFailure = null;
      try previewMesh = build() catch (failure:Exception) previewFailure = '$failure';
    }
    var failure = previewFailure;
    if (failure != null) throw failure;
    return previewMesh;
  }

  public function preview(?scene:EditorScene):Null<Mesh> {
    if (mountEnabled) {
      if (scene == null) return null;
      var spec = mountSpec(scene), parent = scene.extrusionPlacement.target(spec.parent), part = accessory();
      var key = "mount:" + mountExistingId + ":" + selectedId + ":" + ExtrusionMount.encode(spec) + ":"
        + parent.member.section.spec.designation + ":" + parent.member.length;
      return built(key, () -> {
        var shape = ExtrusionMount.preview(parent.member, part, spec);
        defer shape.close();
        return shape.shape.tessellate(0.3, 0.5);
      });
    }
    var selected = selection();
    if (selected == null) return null;
    var id = selected.id, cutLength:Float;
    try cutLength = selected.kind == "profile" ? length() : 100 catch (_:Exception) return null;
    return built(id + ":" + cutLength, () -> {
      var part = ExtrusionLibrary.component(id, cutLength).geometry();
      defer part.close();
      return part.shape.tessellate(0.5, 0.75);
    });
  }
}
