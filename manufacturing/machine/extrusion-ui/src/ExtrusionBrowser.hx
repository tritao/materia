package materia.machine.extrusion.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.cad.Mesh;
import materia.machine.extrusion.ExtrusionAccessory;
import materia.machine.extrusion.ExtrusionLibrary;
import materia.machine.extrusion.ExtrusionLibrary.ExtrusionLibraryEntry;
import materia.machine.extrusion.ExtrusionMount;
import materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate;
import materia.machine.extrusion.ui.ExtrusionEditing;
import materia.machine.extrusion.ui.ExtrusionEditing.ExtrusionEditingSurface;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import std.Observable;

/** Retained browser state; geometry is generated once per selected part and applied cut length. */
class ExtrusionBrowser implements Observable {
  /** Host extension slot key storing the per-host extrusion library browser. */
  public static final HOST_KEY = ExtensionKey<ExtrusionBrowser>("assembly.extrusion-browser",
    raw -> raw as? ExtrusionBrowser);

  /** Returns the per-host extrusion library browser, creating and registering it on first access. */
  public static function of(host:WorkbenchHost):ExtrusionBrowser
    return host.extensions.getOrCreate(HOST_KEY, () -> ExtrusionBrowser());

  public var query:String = "";
  public var series:String = "";
  public var kind:String = "";
  public var selectedId:String = "profile:I5-1x1";
  public var lengthText:String = "100";
  public var error:Null<String>;
  public private(set) var last:Null<{id:String, length:Float, mate:Null<ExtrusionSlotMate>}>;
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

  public function new() entries = ExtrusionLibrary.search();

  internal static function isUnsignedDecimal(text:String, allowExponent:Bool):Bool {
    if (text == "") return false;
    final cursor = std.text.TextCursor(text);
    var digits = 0;
    while (!cursor.atEnd()) {
      final code = cursor.peek();
      if (code >= "0".code && code <= "9".code) {
        digits++;
        cursor.advance();
      } else {
        break;
      }
    }
    if (cursor.skip(".".code)) {
      while (!cursor.atEnd()) {
        final code = cursor.peek();
        if (code >= "0".code && code <= "9".code) {
          digits++;
          cursor.advance();
        } else {
          break;
        }
      }
    }
    if (digits == 0) return false;
    if (cursor.atEnd()) return true;
    if (!allowExponent) return false;
    final exp = cursor.advance();
    if (exp != "e".code && exp != "E".code) return false;
    if (!cursor.atEnd()) {
      final sign = cursor.peek();
      if (sign == "+".code || sign == "-".code) cursor.advance();
    }
    var expDigits = 0;
    while (!cursor.atEnd()) {
      final code = cursor.advance();
      if (code >= "0".code && code <= "9".code) expDigits++;
      else return false;
    }
    return expDigits > 0;
  }

  static function isUnsignedInteger(text:String):Bool {
    if (text == "") return false;
    for (code in text.codePoints()) {
      if (code < "0".code || code > "9".code) return false;
    }
    return true;
  }

  static function splitWords(text:String):Array<String> {
    final trimmed = text.trim().toLowerCase();
    if (trimmed == "") return [];
    final result:Array<String> = [];
    var start:Null<std.text.TextIndex> = null;
    for (idx in trimmed.indices()) {
      final code = trimmed.codePointAt(idx);
      final space = code == 32 || code == 9 || code == 10 || code == 13;
      if (space) {
        if (start != null) {
          result.push(trimmed.slice(start, idx));
          start = null;
        }
      } else if (start == null) start = idx;
    }
    if (start != null) result.push(trimmed.slice(start));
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
    final previous = last;
    if (previous != null) last = {id: previous.id, length: previous.length, mate: null};
  }

  public function loadFrame(frame:materia.machine.extrusion.ExtrusionFrameBuilder):Void {
    frameProfile = frame.profile;
    frameWidth = '${frame.width}';
    frameDepth = '${frame.depth}';
    frameHeight = '${frame.height}';
    error = null;
  }

  public function frame():materia.machine.extrusion.ExtrusionFrameBuilder {
    final numbers:Array<Float> = [];
    for (text in [frameWidth, frameDepth, frameHeight]) {
      if (!isUnsignedDecimal(text.trim(), false)) throw "Enter frame dimensions in mm";
      numbers.push(Float.parse(text.trim()).unwrapOr(Math.NaN));
    }
    return materia.machine.extrusion.ExtrusionFrameBuilder(frameProfile, numbers[0], numbers[1], numbers[2]);
  }

  public function stockPlan(schedule:materia.machine.extrusion.ExtrusionSchedule):materia.machine
    .extrusion.ExtrusionStockPlan {
    function number(text:String):Float {
      if (!isUnsignedDecimal(text.trim(), false)) throw "Enter stock dimensions in mm";
      final result = Float.parse(text.trim()).unwrapOr(Math.NaN);
      if (!Math.isFinite(result)) throw "Stock dimensions must be finite";
      return result;
    }
    final stocks = [for (text in stockLengths.split(",")) number(text)];
    final offcuts:Array<materia.machine.extrusion.ExtrusionStockPlan.ExtrusionOffcut> = [];
    if (stockOffcuts.trim() != "") {
      for (record in stockOffcuts.split(";")) {
        final fields = record.split(":");
        if (fields.length != 3 || !isUnsignedInteger(fields[2].trim()))
          throw "Offcuts: profile:length:quantity, separated by semicolons";
        final countValue = Float.parse(fields[2].trim().trim()).unwrapOr(Math.NaN);
        if (!Math.isFinite(countValue) || countValue < 1 || countValue > 100000)
          throw "Offcut quantities must be between 1 and 100000";
        final count = countValue.toInt();
        offcuts.push({profile: fields[0].trim(), length: number(fields[1]), quantity: count});
      }
    }
    final profiles = [for (line in schedule.cutList()) line.profile];
    for (offcut in offcuts) {
      if (!profiles.contains(offcut.profile))
        throw "Offcut profile is not in this cut list: " + offcut.profile;
    }
    return materia.machine.extrusion.ExtrusionStockPlan(schedule.cutList(), stocks, number(sawKerf),
      number(reusableMinimum), offcuts);
  }

  public function filtered():Array<ExtrusionLibraryEntry> {
    final words = splitWords(compactDimensions(query));
    return [for (entry in entries) if (matches(entry, words)) entry];
  }

  /** `query` with sizes such as "20 × 40", "20 X 40" and "20*40" written "20x40", as the catalog's titles have them. */
  static function compactDimensions(query:String):String {
    var result = "";
    var index = query.startIndex();
    final end = query.endIndex();
    while (index.isBefore(end)) {
      final next = afterDimensionSign(query, index);
      if (next == null) {
        final step = query.indexAfter(index);
        result += query.slice(index, step);
        index = step;
      } else {
        result += "x";
        index = next;
      }
    }
    return result;
  }

  /** Where the second number starts when only a multiplication sign and spaces part it from one ending at `start`, or null. */
  static function afterDimensionSign(text:String, start:std.text.TextIndex):Null<std.text.TextIndex> {
    if (start.equals(text.startIndex()) || !isDigitAt(text, text.indexBefore(start))) return null;
    var index = start;
    final end = text.endIndex();
    while (index.isBefore(end) && text.codePointAt(index) == " ".code) index = text.indexAfter(index);
    if (!index.isBefore(end)) return null;
    final sign = text.codePointAt(index);
    if (sign != "×".code && sign != "x".code && sign != "X".code && sign != "*".code) return null;
    index = text.indexAfter(index);
    while (index.isBefore(end) && text.codePointAt(index) == " ".code) index = text.indexAfter(index);
    return isDigitAt(text, index) ? index : null;
  }

  static function isDigitAt(text:String, index:std.text.TextIndex):Bool {
    if (!index.isBefore(text.endIndex())) return false;
    final code = text.codePointAt(index);
    return code >= "0".code && code <= "9".code;
  }

  function matches(entry:ExtrusionLibraryEntry, words:Array<String>):Bool {
    if ((series != "" && entry.series != series) || (kind != "" && entry.kind != kind)) return false;
    final slot = entry.series == "" ? "" : entry.series.slice(entry.series.indexAfter(entry.series.startIndex()));
    final text = (entry.id + " " + entry.title + " " + (entry.series.startsWith("I") ? "Type-I" : "Type-B")
      + " slot " + slot).toLowerCase();
    for (word in words) {
      if (!text.contains(word)) return false;
    }
    return true;
  }

  public static function label(entry:ExtrusionLibraryEntry):String {
    if (entry.kind == "profile" || entry.kind == "cap") {
      final spec = materia.machine.extrusion.ExtrusionCatalog.catalog().get(entry.values.token("profile"));
      final grid = materia.machine.extrusion.ExtrusionCatalog.series(spec.series).grid;
      final openCount = [for (face in 0...4) if ((spec.openFaces & (1 << face)) != 0) face].length;
      final variant = spec.openFaces == 15 ? "" : " · " + openCount + " open";
      final source = if (materia.machine.extrusion.SupplierExtrusions.has(spec.designation))
        (if (entry.kind == "profile") " · Motedis CAD" else " · for Motedis") else "";
      return (entry.kind == "cap" ? "Cap · " : "") + (spec.columns * grid) + " × " + (spec.rows * grid)
        + " · " + spec.series + variant + source;
    }
    return entry.kind == "nut"
      ? "Nut " + entry.values.token("thread") + " · " + entry.series
      : "Bracket " + entry.values.token("width") + "× · " + entry.series;
  }

  public function selection():Null<ExtrusionLibraryEntry> {
    for (entry in filtered()) {
      if (entry.id == selectedId) return entry;
    }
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
    var text = lengthText.trim().toLowerCase();
    var scale = 1.0;
    for (unit in [
      {suffix: "mm", scale: 1.0},
      {suffix: "cm", scale: 10.0},
      {suffix: "m", scale: 1000.0},
      {suffix: "in", scale: 25.4}
    ]) {
      if (text.endsWith(unit.suffix)) {
        text = text.removeSuffix(unit.suffix).trim();
        scale = unit.scale;
        break;
      }
    }
    if (!isUnsignedDecimal(text, true)) throw "Enter a positive cut length in mm";
    final value = Float.parse(text).unwrapOr(Math.NaN) * scale;
    if (!Math.isFinite(value) || value <= 0) throw "Enter a positive cut length in mm";
    return value;
  }

  public function useExisting(scene:ExtrusionSceneSurface, id:String):Void {
    final model = scene.extrusionPlacementRef().model(id);
    if (model == null) throw "Select an extrusion accessory";
    final part = model.component();
    if (!(part is ExtrusionAccessory)) throw "Select an extrusion accessory";
    existingAccessory = part;
    mountExistingId = id;
    mountTarget = "";
    mountEnabled = true;
    previewPending = false;
    error = null;
  }

  public function accessory():ExtrusionAccessory {
    final existing = existingAccessory;
    if (mountExistingId != "" && existing != null) return existing;
    final selected = selection();
    if (selected == null || (selected.kind != "nut" && selected.kind != "bracket" && selected.kind != "cap"))
      throw "Choose a nut, bracket or end cap";
    return ExtrusionLibrary.component(selected.id) as? ExtrusionAccessory
      ?? throw Exception("Choose a nut, bracket or end cap");
  }

  public function useTarget(scene:ExtrusionSceneSurface, id:String):Void {
    mountTarget = "";
    previewPending = false;
    final placement = scene.extrusionPlacementRef();
    final target = placement.target(id);
    final part = accessory();
    if (target.member.section.series.id != part.series.id) throw "The profile and accessory use different series";
    if (part.kind == "cap") {
      final spec:ExtrusionSlotMate = {parent: id, face: 0, slot: 0, distance: 0, end: mountEnd};
      placement.frame(part, spec);
      mountTarget = id;
      error = null;
      return;
    }
    final faces = [for (face in 0...4) if (target.member.section.isOpen(face)
      && target.member.section.slotCount(face) >= (part.kind == "bracket" ? part.units : 1)) face];
    if (faces.length == 0) throw "This profile has no compatible open face";
    mountTarget = id;
    mountFace = faces[0];
    mountSlot = 0;
    mountDistance = '${target.member.length / 2}';
    error = null;
  }

  public function pickTarget(scene:ExtrusionSceneSurface, id:String, point:Array<Float>):Void {
    mountTarget = "";
    previewPending = false;
    final spec = scene.extrusionPlacementRef().pick(id, point, accessory());
    if (spec.end != null) mountEnd = spec.end;
    mountTarget = spec.parent;
    mountFace = spec.face;
    mountSlot = spec.slot;
    mountDistance = '${spec.distance.roundTo(3)}';
    error = null;
  }

  public function mountSpec(scene:ExtrusionSceneSurface):ExtrusionSlotMate {
    final placement = scene.extrusionPlacementRef();
    if (accessory().kind == "cap") {
      final spec:ExtrusionSlotMate = {parent: mountTarget, face: 0, slot: 0, distance: 0, end: mountEnd};
      placement.frame(accessory(), spec);
      return spec;
    }
    if (!isUnsignedDecimal(mountDistance.trim(), true))
      throw "Enter a distance from the profile start in mm";
    final spec:ExtrusionSlotMate = {
      parent: mountTarget,
      face: mountFace,
      slot: mountSlot,
      distance: Float.parse(mountDistance.trim()).unwrapOr(Math.NaN)
    };
    placement.frame(accessory(), spec);
    return spec;
  }

  public function canInsert(?scene:ExtrusionSceneSurface):Bool {
    if (mountEnabled) {
      if (scene == null) return false;
      try {
        mountSpec(scene);
        return true;
      } catch (_:Exception) return false;
    }
    final selected = selection();
    if (selected == null) return false;
    if (selected.kind != "profile") return true;
    try {
      length();
      return true;
    } catch (_:Exception) return false;
  }

  public function insert(scene:ExtrusionEditingSurface, repeat:Bool = false):Bool {
    if (!repeat && mountEnabled && mountExistingId != "") {
      final id = mountExistingId;
      final changed = ExtrusionEditing.mountExtrusion(scene, id, mountSpec(scene));
      if (changed) {
        scene.select(id);
        mountEnabled = false;
        mountExistingId = "";
        existingAccessory = null;
        error = null;
      }
      return changed;
    }
    var id:String;
    var cutLength:Float;
    var mate:Null<ExtrusionSlotMate> = null;
    if (repeat) {
      final previous = last;
      if (previous == null) throw "Insert a library part before repeating it";
      id = previous.id;
      cutLength = previous.length;
      mate = previous.mate;
    } else {
      final selected = selection();
      if (selected == null) throw "Select a part from the results";
      id = selected.id;
      cutLength = selected.kind == "profile" ? length() : 100;
      if (mountEnabled) mate = mountSpec(scene);
    }
    final inserted = ExtrusionEditing.insertExtrusion(scene, id, cutLength, mate);
    if (inserted) {
      last = {id: id, length: cutLength, mate: mate};
      previewPending = false;
      error = null;
    }
    return inserted;
  }

  /** What "Repeat last" inserts. */
  public function lastLabel():Null<String> {
    final previous = last;
    if (previous == null) return null;
    for (entry in entries) {
      if (entry.id == previous.id) {
        return label(entry)
          + (entry.kind == "profile" ? " · " + previous.length.roundTo(3) + " mm" : "")
          + (previous.mate == null ? "" : ", mounted at the same place");
      }
    }
    return previous.id;
  }

  /** Lets the preview follow the typed length or position, once that is valid. */
  public function applyPreview(?scene:ExtrusionSceneSurface):Void {
    if (canInsert(scene)) previewPending = false;
  }

  /** The preview to show now. While typed input is pending it is the one already built, or its failure. */
  public function shownPreview(?scene:ExtrusionSceneSurface):Null<Mesh> {
    if (!previewPending) return preview(scene);
    final failure = previewFailure;
    if (failure != null) throw failure;
    return previewMesh;
  }

  /** Builds geometry once for each key, and throws the same failure for as long as the key stays. */
  public function built(key:String, build:() -> Mesh):Null<Mesh> {
    if (key != previewKey) {
      previewKey = key;
      previewMesh = null;
      previewFailure = null;
      try previewMesh = build() catch (failure:Exception) previewFailure = '$failure';
    }
    final failure = previewFailure;
    if (failure != null) throw failure;
    return previewMesh;
  }

  public function preview(?scene:ExtrusionSceneSurface):Null<Mesh> {
    if (mountEnabled) {
      if (scene == null) return null;
      final spec = mountSpec(scene);
      final parent = scene.extrusionPlacementRef().target(spec.parent);
      final part = accessory();
      final key = "mount:" + mountExistingId + ":" + selectedId + ":" + ExtrusionMount.encode(spec) + ":"
        + parent.member.section.spec.designation + ":" + parent.member.length;
      return built(key, () -> {
        final shape = ExtrusionMount.preview(parent.member, part, spec);
        defer shape.close();
        return shape.shape.tessellate(0.3, 0.5);
      });
    }
    final selected = selection();
    if (selected == null) return null;
    final id = selected.id;
    var cutLength:Float;
    try cutLength = selected.kind == "profile" ? length() : 100 catch (_:Exception) return null;
    return built(id + ":" + cutLength, () -> {
      final part = ExtrusionLibrary.component(id, cutLength).geometry();
      defer part.close();
      return part.shape.tessellate(0.5, 0.75);
    });
  }
}
