package machinekit.testing;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentRegistry;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ConnectorRole;
import machinekit.component.MachineComponent;
import machinekit.component.MachineKitComponents;
import machinekit.structural.FrameAssembly;
import machinekit.structural.FrameAssembly.CutListLine;
import machinekit.structural.TSlotExtrusion;
import materia.assembly.AssemblyFrames;
import std.collections.ReadonlyArray;

/**
 * Application recipes used by picking-station assembly tests. They stay out of MachineKit's shared default
 * registry: a caller that loads or audits them registers them into its own registry with `register`.
 */
class PickingStationRecipesFixture {
  static var types:Null<Array<ComponentType>>;
  static function length(name:String,
      value:Float):machinekit.component.ComponentParameter return ComponentRecipeSupport.length(name, value);

  public static function all():ReadonlyArray<ComponentType> {
    if (types == null) {
      types = [
        new ComponentType("pickingstation.rack-frame",
          [
            length("width", 900),
            length("depth", 600),
            length("height", 1800),
            length("footHeight", 25),
            ComponentRecipeSupport.count("shelfCount", 2),
            length("shelfSpacing", 300)
          ],
          v -> new RackFrameFixture(v.number("width"),
          v.number("depth"),
          v.number("height"),
          v.number("footHeight"),
          v.integer("shelfCount"),
          v.number("shelfSpacing")),
          true).procured(_ -> Make("extrusion cutting and assembly")),
        new ComponentType("pickingstation.shelf",
          [
            length("width", 800),
            length("depth", 400),
            length("thickness", 18),
            ComponentRecipeSupport.scalar("inclinationDegrees", 0, -30, 30)
          ],
          v -> new ShelfAssemblyFixture(v.number("width"),
          v.number("depth"),
          v.number("thickness"),
          v.number("inclinationDegrees")),
          true).procured(_ -> Make("wood cutting and assembly")),
        new ComponentType("pickingstation.bin",
          [length("width", 220), length("depth", 300), length("height", 180), length("wallThickness", 3)],
          v -> new StorageBinFixture(v.number("width"), v.number("depth"), v.number("height"),
          v.number("wallThickness")),
          true).procured(_ -> Buy(null, null, null)).requiringInputs([
            "width",
            "depth",
            "height",
            "wallThickness"
          ]),
        new ComponentType("pickingstation.indicator",
          [length("width", 70), length("depth", 24), length("height", 48), length("confirmationDiameter", 18)],
          v -> new PickIndicatorFixture(v.number("width"),
          v.number("depth"),
          v.number("height"),
          v.number("confirmationDiameter")),
          true).procured(_ -> Buy(null, null, null)).requiringInputs([
            "width",
            "depth",
            "height",
            "confirmationDiameter"
          ]),
        new ComponentType("pickingstation.adjustable-foot",
          [length("diameter", 35), length("height", 25)],
          v -> new AdjustableFootFixture(v.number("diameter"), v.number("height")),
          true).procured(_ -> Buy(null, null, null)).requiringInputs([
            "diameter",
            "height"
          ])
      ];
    }
    return types;
  }

  /** Adds the picking-station recipes to `registry`. */
  public static function register(registry:ComponentRegistry):Void for (type in all()) registry.register(type);

  /** MachineKit's built-in recipes plus the picking-station ones. */
  public static function registry():ComponentRegistry {
    var registry = MachineKitComponents.standard();
    register(registry);
    return registry;
  }

  public static function rackFrame():ComponentType return all()[0];
  public static function shelf():ComponentType return all()[1];
  public static function bin():ComponentType return all()[2];
  public static function indicator():ComponentType return all()[3];
  public static function foot():ComponentType return all()[4];

  public static function values(component:MachineComponent):ComponentValues {
    var result = new ComponentValues();
    if ((component is RackFrameFixture)) {
      var part = cast(component, RackFrameFixture);
      result.setNumber("width", part.width).setNumber("depth", part.depth).setNumber("height",
        part.height).setNumber("footHeight",
        part.footHeight).setInteger("shelfCount",
        part.shelfCount).setNumber("shelfSpacing",
        part.shelfSpacing);
    } else if ((component is ShelfAssemblyFixture)) {
      var part = cast(component, ShelfAssemblyFixture);
      result.setNumber("width",
        part.width).setNumber("depth", part.depth).setNumber("thickness",
        part.thickness).setNumber("inclinationDegrees",
        part.inclinationDegrees);
    } else if ((component is StorageBinFixture)) {
      var part = cast(component, StorageBinFixture);
      result.setNumber("width", part.width).setNumber("depth", part.depth).setNumber("height",
        part.height).setNumber("wallThickness",
        part.wallThickness);
    } else if ((component is PickIndicatorFixture)) {
      var part = cast(component, PickIndicatorFixture);
      result.setNumber("width", part.width).setNumber("depth", part.depth).setNumber("height",
        part.height).setNumber("confirmationDiameter",
        part.confirmationDiameter);
    } else if ((component is AdjustableFootFixture)) {
      var part = cast(component, AdjustableFootFixture);
      result.setNumber("diameter", part.diameter).setNumber("height", part.height);
    } else {
      throw 'Unknown picking-station component "${component.designation}"';
    }
    return result.setToken("material", component.materialSpec());
  }
}

/** Extrusion frame for the storage rack. Member stock is exposed through cutList(). */
class RackFrameFixture extends MachineComponent {
  override public function componentType():Null<ComponentType> return PickingStationRecipesFixture.rackFrame();
  override public function values():ComponentValues return PickingStationRecipesFixture.values(this);
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final footHeight:Float;
  public final shelfCount:Int;
  public final shelfSpacing:Float;
  public final profile:TSlotExtrusion;
  final assembly:FrameAssembly;
  final memberNames:Array<String>;

  public function new(width:Float,
      depth:Float,
      height:Float,
      footHeight:Float = 25,
      shelfCount:Int = 2,
      shelfSpacing:Float = 300) {
    if (!positive(width) || !positive(depth)
      || !positive(height) || !positive(footHeight)) {
      throw "Rack frame dimensions must be finite and positive";
    }
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.footHeight = footHeight;
    this.shelfCount = shelfCount;
    this.shelfSpacing = shelfSpacing;
    profile = TSlotExtrusion.forProfile("HFS5-2020");
    assembly = new FrameAssembly();
    memberNames = [];
    buildFrame();
    super('RACK-FRAME-${fmt(width)}x${fmt(depth)}x${fmt(height)}',
      '2020 T-slot extrusion storage rack frame',
      "aluminium 6061");
    addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  public function cutList():Array<CutListLine> return assembly.cutList();
  public function memberCuts():Array<{name:String, length:Float}> return [for (name in memberNames) {
    name: name, length: assembly.cutLength(name)
  }];
  public function memberGeometry(name:String):Part return assembly.geometry(name);

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var parts:Array<Feature> = [];
    for (name in memberNames) b.group(name, () -> parts.push(b.label(assembly.recordMember(b, name), "Member")));
    return b.label(b.unionAll(parts), "Frame");
  }

  function buildFrame():Void {
    var x = width / 2 - profile.size / 2, y = depth / 2 - profile.size / 2;
    var innerX = width / 2 - profile.size, innerY = depth / 2 - profile.size;
    for (corner in [
      {name: "front-left", x: -x, y: -y},
      {name: "front-right", x: x, y: -y},
      {name: "back-left", x: -x, y: y},
      {name: "back-right", x: x, y: y}
    ]) {
      assembly.point(corner.name + "-bottom", corner.x, corner.y, footHeight);
      assembly.point(corner.name + "-top", corner.x, corner.y, height);
      addMember(corner.name, corner.name + "-bottom", corner.name + "-top");
    }
    var levels:Array<Float> = [footHeight, height];
    for (index in 1...shelfCount + 1) levels.push(footHeight + shelfSpacing * index);
    for (levelIndex in 0...levels.length) {
      var z = levels[levelIndex];
      assembly.point('rail-left-$levelIndex', -innerX, -y, z);
      assembly.point('rail-right-$levelIndex', innerX, -y, z);
      assembly.point('rail-back-left-$levelIndex', -innerX, y, z);
      assembly.point('rail-back-right-$levelIndex', innerX, y, z);
      assembly.point('side-left-front-$levelIndex', -x, -innerY, z);
      assembly.point('side-left-back-$levelIndex', -x, innerY, z);
      assembly.point('side-right-front-$levelIndex', x, -innerY, z);
      assembly.point('side-right-back-$levelIndex', x, innerY, z);
      addMember('front-rail-$levelIndex', 'rail-left-$levelIndex', 'rail-right-$levelIndex');
      addMember('back-rail-$levelIndex', 'rail-back-left-$levelIndex', 'rail-back-right-$levelIndex');
      addMember('left-rail-$levelIndex', 'side-left-front-$levelIndex', 'side-left-back-$levelIndex');
      addMember('right-rail-$levelIndex', 'side-right-front-$levelIndex', 'side-right-back-$levelIndex');
    }
  }

  function addMember(name:String, start:String, end:String):Void {
    assembly.member(name, start, end, profile);
    memberNames.push(name);
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return '${value.roundTo(1)}';
}

/** Flat sheet shelf with separate supports and a front retaining lip. */
class ShelfAssemblyFixture extends MachineComponent {
  override public function componentType():Null<ComponentType> return PickingStationRecipesFixture.shelf();
  override public function values():ComponentValues return PickingStationRecipesFixture.values(this);
  public final width:Float;
  public final depth:Float;
  public final thickness:Float;
  public final inclinationDegrees:Float;
  public static inline final RETAINING_LIP_HEIGHT:Float = 55;
  public static inline final RETAINING_LIP_THICKNESS:Float = 18;

  public function new(width:Float, depth:Float, thickness:Float = 18, inclinationDegrees:Float = 0) {
    if (!positive(width)
      || !positive(depth) || !positive(thickness)) {
      throw "Shelf dimensions must be finite and positive";
    }
    if (!Math.isFinite(inclinationDegrees)
      || Math.abs(inclinationDegrees) > 30) {
      throw "Shelf inclination must be between -30 and 30 degrees";
    }
    this.width = width;
    this.depth = depth;
    this.thickness = thickness;
    this.inclinationDegrees = inclinationDegrees;
    super('SHELF-${fmt(width)}x${fmt(depth)}', 'Sheet shelf with supports and retaining lip', "birch plywood");
    addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("support", ConnectorRole.Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float, z:Float):Feature
      return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    var panel = b.label(box(width, depth, thickness, 0, 0, 0), "Panel");
    if (detail == Envelope) return incline(b, panel);
    var supportWidth = Math.min(40, width / 4);
    var supportHeight = Math.max(20, thickness * 1.5);
    var supportDepth = Math.max(20, depth - 30);
    var supportA = b.label(box(supportWidth, supportDepth, supportHeight, -width / 2 + supportWidth, 0, -supportHeight),
      "Left support");
    var supportB = b.label(box(supportWidth, supportDepth, supportHeight, width / 2 - supportWidth, 0, -supportHeight),
      "Right support");
    var lip = b.label(box(width, RETAINING_LIP_THICKNESS, RETAINING_LIP_HEIGHT, 0,
      -depth / 2 + RETAINING_LIP_THICKNESS / 2, thickness), "Retaining lip");
    return incline(b, b.label(b.unionAll([panel, supportA, supportB, lip]), "Shelf"));
  }

  function incline(b:DocumentBuilder, feature:Feature):Feature {
    if (inclinationDegrees == 0) return feature;
    return b.label(b.rotate(feature, new Vector(0, 0, 0), Vector.X(),
      inclinationDegrees * Math.PI / 180), "Inclined");
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return '${value.roundTo(1)}';
}

typedef StorageBinEnvelope = {
  var width:Float;
  var depth:Float;
  var height:Float;
}

/** Open-top storage bin. The Envelope detail is the external package envelope. */
class StorageBinFixture extends MachineComponent {
  override public function componentType():Null<ComponentType> return PickingStationRecipesFixture.bin();
  override public function values():ComponentValues return PickingStationRecipesFixture.values(this);
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final wallThickness:Float;

  public function new(width:Float, depth:Float, height:Float, wallThickness:Float = 3) {
    if (!positive(width) || !positive(depth)
      || !positive(height) || !positive(wallThickness)) {
      throw "Storage bin dimensions must be finite and positive";
    }
    if (2 * wallThickness >= Math.min(width, Math.min(depth, height))) throw "Storage bin wall thickness is too large";
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.wallThickness = wallThickness;
    super('BIN-${fmt(width)}x${fmt(depth)}x${fmt(height)}',
      'Open-top storage bin ${fmt(width)} x ${fmt(depth)} x ${fmt(height)} mm');
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("base", ConnectorRole.Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("pick", ConnectorRole.Face, AssemblyFrames.axial(0, -depth / 2, height));
  }

  public function externalEnvelope():StorageBinEnvelope return {width: width, depth: depth, height: height};

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) {
      return b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height),
        "Envelope");
    }
    var inner = width - 2 * wallThickness;
    return b.label(b.unionAll([
      wall(b, "bottom", width, depth, wallThickness, 0, 0),
      wall(b, "left", wallThickness, depth, height, -(width - wallThickness) / 2, 0),
      wall(b, "right", wallThickness, depth, height, (width - wallThickness) / 2, 0),
      wall(b, "front", inner, wallThickness, height, 0, -(depth - wallThickness) / 2),
      wall(b, "back", inner, wallThickness, height, 0, (depth - wallThickness) / 2)
    ]), "Storage bin");
  }

  static function wall(b:DocumentBuilder,
      tag:String, sizeX:Float, sizeY:Float, sizeZ:Float, x:Float, y:Float):Feature
    return b.label(b.boxBetween(x - sizeX / 2, x + sizeX / 2, y - sizeY / 2, y + sizeY / 2, 0, sizeZ), tag);

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return '${value.roundTo(1)}';
}

/** Simplified pick indicator housing, light, quantity display, and confirmation target. */
class PickIndicatorFixture extends MachineComponent {
  override public function componentType():Null<ComponentType> return PickingStationRecipesFixture.indicator();
  override public function values():ComponentValues return PickingStationRecipesFixture.values(this);
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final confirmationDiameter:Float;

  public function new(width:Float = 70, depth:Float = 24, height:Float = 48, confirmationDiameter:Float = 18) {
    if (!positive(width) || !positive(depth) || !positive(height)
      || !positive(confirmationDiameter)) {
      throw "Pick indicator dimensions must be finite and positive";
    }
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.confirmationDiameter = confirmationDiameter;
    super('PICK-INDICATOR-${fmt(width)}', 'Pick indicator housing with light, quantity display, and confirm target');
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("mount", ConnectorRole.Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("confirmation", ConnectorRole.Face, AssemblyFrames.axial(0, -depth / 2, height * 0.25));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var housing = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "housing");
    if (detail == Envelope) return housing;
    var display = b.label(b.boxBetween(-width * 0.31, width * 0.31, -depth / 2 - 2, -depth / 2, height * 0.48,
      height * 0.68), "display");
    return b.label(b.unionAll([
      housing,
      display,
      b.label(b.cylinderAlong(new Vector(0, 0, height * 0.78), Vector.Y(), width * 0.12, -depth / 2 - 3, -depth / 2),
        "light"),
      b.label(b.cylinderAlong(new Vector(0, 0, height * 0.22), Vector.Y(), confirmationDiameter / 2, -depth / 2 - 3,
        -depth / 2), "confirmation")
    ]), "Pick indicator");
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return '${value.roundTo(1)}';
}

/** Small adjustable foot used by the picking rack fixture. */
class AdjustableFootFixture extends MachineComponent {
  override public function componentType():Null<ComponentType> return PickingStationRecipesFixture.foot();
  override public function values():ComponentValues return PickingStationRecipesFixture.values(this);
  public final diameter:Float;
  public final height:Float;

  public function new(diameter:Float = 35, height:Float = 25) {
    if (!Math.isFinite(diameter) || !Math.isFinite(height)
      || diameter <= 0 || height <= 0) {
      throw "Adjustable foot dimensions must be finite and positive";
    }
    this.diameter = diameter;
    this.height = height;
    super('ADJUSTABLE-FOOT-${fmt(diameter)}', 'Simplified adjustable machine foot', "steel");
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.label(b.unionAll([
    b.label(b.cylinderZ(diameter / 2, 0, Math.min(8, height)), "pad"),
    b.label(b.cylinderZ(diameter * 0.22, Math.min(7, height - 1), height), "stem")
  ]), "Adjustable foot");

  static function fmt(value:Float):String return '${value.roundTo(1)}';
}

/** Adjacent operator bench with an extrusion frame, worktop, and simple screen mount. */
class OperatorBenchFixture extends MachineComponent {
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final worktopThickness:Float;
  final frame:TSlotExtrusion;
  final frameAssembly:FrameAssembly;
  final frameMembers:Array<String>;

  public function new(drawing:String, width:Float = 900, depth:Float = 600, height:Float = 850,
      worktopThickness:Float = 18) {
    if (!positive(width) || !positive(depth) || !positive(height)
      || !positive(worktopThickness)) {
      throw "Operator bench dimensions must be finite and positive";
    }
    if (worktopThickness >= height) throw "Bench worktop is thicker than its height";
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.worktopThickness = worktopThickness;
    frame = TSlotExtrusion.forProfile("HFS5-2020");
    frameAssembly = new FrameAssembly();
    frameMembers = [];
    buildFrame();
    super('OPERATOR-BENCH-${fmt(width)}x${fmt(depth)}',
      'Operator bench with extrusion frame, sheet worktop, and screen mount',
      "aluminium 6061");
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("extrusion cutting and assembly")));
    addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  public function frameCutList():Array<CutListLine> return frameAssembly.cutList();
  public function memberCuts():Array<{name:String, length:Float}> return [for (name in frameMembers) {
    name: name, length: frameAssembly.cutLength(name)
  }];

  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      machinekit.component.ComponentNumberKey.encode(width),
      machinekit.component.ComponentNumberKey.encode(depth),
      machinekit.component.ComponentNumberKey.encode(height),
      machinekit.component.ComponentNumberKey.encode(worktopThickness)
    ].join("|"), 1);
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float, z:Float):Feature
      return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    var parts:Array<Feature> = [];
    for (name in frameMembers) b.group(name, () -> parts.push(b.label(frameAssembly.recordMember(b, name), "Member")));
    parts.push(b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, height - worktopThickness, height),
      "Worktop"));
    if (detail == Preview) {
      var postHeight = 260.0, back = depth / 2 - frame.size;
      parts.push(b.label(box(frame.size, frame.size, postHeight, 0, back, height), "Screen post"));
      parts.push(b.label(box(360, frame.size, frame.size, 0, back, height + postHeight - frame.size), "Screen rail"));
      parts.push(b.label(box(320, 35, 190, 0, back - 20, height + 50), "Screen"));
    }
    return b.label(b.unionAll(parts), "Bench");
  }

  function buildFrame():Void {
    var x = width / 2 - frame.size / 2, y = depth / 2 - frame.size / 2;
    for (corner in [
      {name: "front-left", x: -x, y: -y},
      {name: "front-right", x: x, y: -y},
      {name: "back-left", x: -x, y: y},
      {name: "back-right", x: x, y: y}
    ]) {
      frameAssembly.point(corner.name + "-floor", corner.x, corner.y, 0);
      frameAssembly.point(corner.name + "-top", corner.x, corner.y, height - worktopThickness);
      addMember(corner.name, corner.name + "-floor", corner.name + "-top");
    }
    var innerX = width / 2 - frame.size, innerY = depth / 2 - frame.size;
    frameAssembly.point("front-left-rail", -innerX, -y, height - worktopThickness);
    frameAssembly.point("front-right-rail", innerX, -y, height - worktopThickness);
    frameAssembly.point("back-left-rail", -innerX, y, height - worktopThickness);
    frameAssembly.point("back-right-rail", innerX, y, height - worktopThickness);
    frameAssembly.point("left-front-rail", -x, -innerY, height - worktopThickness);
    frameAssembly.point("left-back-rail", -x, innerY, height - worktopThickness);
    frameAssembly.point("right-front-rail", x, -innerY, height - worktopThickness);
    frameAssembly.point("right-back-rail", x, innerY, height - worktopThickness);
    addMember("front-rail", "front-left-rail", "front-right-rail");
    addMember("back-rail", "back-left-rail", "back-right-rail");
    addMember("left-rail", "left-front-rail", "left-back-rail");
    addMember("right-rail", "right-front-rail", "right-back-rail");
  }

  function addMember(name:String, start:String, end:String):Void {
    frameAssembly.member(name, start, end, frame);
    frameMembers.push(name);
  }

  static function positive(value:Float):Bool return Math.isFinite(value) && value > 0;
  static function fmt(value:Float):String return '${value.roundTo(1)}';
}
