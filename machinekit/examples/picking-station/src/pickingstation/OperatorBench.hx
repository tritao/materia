package pickingstation;

import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.structural.FrameAssembly;
import machinekit.structural.FrameAssembly.CutListLine;
import machinekit.structural.TSlotExtrusion;

/** Adjacent operator bench with an extrusion frame, worktop, and simple screen mount. */
class OperatorBench extends MachineComponent {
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
      || !positive(worktopThickness)) throw "Operator bench dimensions must be finite and positive";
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
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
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
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):cadkit.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z, z + h);
    var parts:Array<cadkit.parametric.Feature> = [];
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
  static function fmt(value:Float):String return Std.string(Math.round(value * 10) / 10);
}
