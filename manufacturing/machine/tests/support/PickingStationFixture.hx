package materia.machine.testing;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.InstancePath;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.Bom;
import materia.machine.component.MachineComponent;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.testing.PickingStationPartsFixture.AdjustableFootFixture;
import materia.machine.testing.PickingStationPartsFixture.OperatorBenchFixture;
import materia.machine.testing.PickingStationPartsFixture.PickIndicatorFixture;
import materia.machine.testing.PickingStationPartsFixture.RackFrameFixture;
import materia.machine.testing.PickingStationPartsFixture.ShelfAssemblyFixture;
import materia.machine.testing.PickingStationPartsFixture.StorageBinFixture;
import std.collections.ReadonlyArray;

/** One named component occurrence in a picking-station fixture. */
typedef StationInstanceFixture = {
  var id:String;
  var label:String;
  var component:MachineComponent;
  var pose:AssemblyFrame;
}

/** Optional dimension overrides for `PickingStationConfigFixture`. */
typedef PickingStationConfigOptions = {
  ?binWidth:Float,
  ?binDepth:Float,
  ?binHeight:Float,
  ?binWallThickness:Float,
  ?binsPerShelf:Int,
  ?shelfCount:Int,
  ?shelfSpacing:Float,
  ?rackDepth:Float,
  ?benchWidth:Float,
  ?benchHeight:Float,
  ?benchDepth:Float,
  ?shelfInclinationDegrees:Float
}

/** Validated dimensions shared by the picking-station fixture. */
class PickingStationConfigFixture {
  public static inline final FRAME_SIZE:Float = 20;
  public static inline final FOOT_HEIGHT:Float = 25;
  public static inline final BIN_GAP:Float = 20;
  public static inline final BIN_SIDE_CLEARANCE:Float = 20;
  public static inline final INDICATOR_DEPTH:Float = 24;

  public final binWidth:Float;
  public final binDepth:Float;
  public final binHeight:Float;
  public final binWallThickness:Float;
  public final binsPerShelf:Int;
  public final shelfCount:Int;
  public final shelfSpacing:Float;
  public final rackDepth:Float;
  public final benchWidth:Float;
  public final benchHeight:Float;
  public final benchDepth:Float;
  public final shelfInclinationDegrees:Float;

  public function new(?options:PickingStationConfigOptions) {
    final binWidth = options?.binWidth ?? 220.0;
    final binDepth = options?.binDepth ?? 300.0;
    final binHeight = options?.binHeight ?? 180.0;
    final binWallThickness = options?.binWallThickness ?? 3.0;
    final binsPerShelf = options?.binsPerShelf ?? 3;
    final shelfCount = options?.shelfCount ?? 2;
    final shelfSpacing = options?.shelfSpacing ?? 300.0;
    final rackDepth = options?.rackDepth ?? 380.0;
    final benchWidth = options?.benchWidth ?? 900.0;
    final benchHeight = options?.benchHeight ?? 850.0;
    final benchDepth = options?.benchDepth ?? 600.0;
    final shelfInclinationDegrees = options?.shelfInclinationDegrees ?? 0.0;
    this.binWidth = binWidth;
    this.binDepth = binDepth;
    this.binHeight = binHeight;
    this.binWallThickness = binWallThickness;
    this.binsPerShelf = binsPerShelf;
    this.shelfCount = shelfCount;
    this.shelfSpacing = shelfSpacing;
    this.rackDepth = rackDepth;
    this.benchWidth = benchWidth;
    this.benchHeight = benchHeight;
    this.benchDepth = benchDepth;
    this.shelfInclinationDegrees = shelfInclinationDegrees;
    for (value in [
      binWidth,
      binDepth,
      binHeight,
      binWallThickness,
      shelfSpacing,
      rackDepth,
      benchWidth,
      benchHeight,
      benchDepth
    ]) {
      if (!finitePositive(value)) throw "Picking-station dimensions must be finite and positive";
    }
    if (binsPerShelf < 1 || shelfCount < 1) throw "Picking station needs bins and shelves";
    if (binWallThickness * 2 >= Math.min(binWidth,
      Math.min(binDepth, binHeight))) {
      throw "Bin wall thickness leaves no usable bin envelope";
    }
    if (!Math.isFinite(shelfInclinationDegrees)
      || Math.abs(shelfInclinationDegrees) > 30) {
      throw "Shelf inclination must be between -30 and 30 degrees";
    }
    if (rackDepth < binDepth + 70) throw "Rack depth does not leave clearance around the bins";
    final inclination = Math.abs(shelfInclinationDegrees) * Math.PI / 180;
    if (shelfSpacing <= binHeight * Math.cos(inclination)
      + binDepth * Math.sin(inclination) + 50) {
      throw "Shelf spacing does not leave bin clearance";
    }
    if (benchHeight <= 100 || benchWidth <= 100 || benchDepth <= 100) throw "Bench dimensions are too small";
  }

  public static function defaults():PickingStationConfigFixture return PickingStationConfigFixture();

  public var rackWidth:Float {
    get return binsPerShelf
      * binWidth + (binsPerShelf - 1) * BIN_GAP + 2 * BIN_SIDE_CLEARANCE + 2 * FRAME_SIZE;
  }

  public var usableShelfWidth:Float {
    get return rackWidth - 2 * FRAME_SIZE;
  }

  public var shelfWidth:Float {
    get return rackWidth - 2 * FRAME_SIZE;
  }

  public var shelfDepth:Float {
    get return rackDepth - 2 * FRAME_SIZE;
  }

  public var rackHeight:Float {
    get return FOOT_HEIGHT + shelfSpacing * (shelfCount + 1);
  }

  public function shelfZ(shelfIndex:Int):Float {
    if (shelfIndex < 1 || shelfIndex > shelfCount) throw 'Shelf index $shelfIndex is outside 1..$shelfCount';
    return FOOT_HEIGHT + shelfSpacing * shelfIndex;
  }

  public function binX(binIndex:Int):Float {
    if (binIndex < 1 || binIndex > binsPerShelf) throw 'Bin index $binIndex is outside 1..$binsPerShelf';
    final first = -usableShelfWidth / 2 + BIN_SIDE_CLEARANCE + binWidth / 2;
    return first + (binIndex - 1) * (binWidth + BIN_GAP);
  }

  public function binY():Float return
    -rackDepth / 2 + FRAME_SIZE + ShelfAssemblyFixture.RETAINING_LIP_THICKNESS + 2 + binDepth / 2;
  public function indicatorY():Float return -rackDepth / 2 - INDICATOR_DEPTH / 2 - 4;

  public function positionId(shelfIndex:Int, binIndex:Int,
      prefix:String = "rack-01"):String return '$prefix/shelf-${twoDigits(shelfIndex)}/bin-${twoDigits(binIndex)}';

  public function indicatorId(shelfIndex:Int, binIndex:Int,
      prefix:String = "rack-01"):String return positionId(shelfIndex, binIndex, prefix) + "/indicator";

  static function twoDigits(value:Int):String return value < 10 ? "0" + value : '$value';
  static function finitePositive(value:Float):Bool return Math.isFinite(value) && value > 0;
}

/** Addressed storage location with geometry and container clearance data. */
class StoragePositionFixture {
  public final id:String;
  public final placement:AssemblyFrame;
  public final indicatorId:String;
  public final indicatorPlacement:AssemblyFrame;
  public final allowedContainerWidth:Float;
  public final allowedContainerDepth:Float;
  public final allowedContainerHeight:Float;

  public function new(config:PickingStationConfigFixture, public final shelfIndex:Int, public final binIndex:Int,
      prefix:String = "rack-01") {
    id = config.positionId(shelfIndex, binIndex, prefix);
    final radians = config.shelfInclinationDegrees * Math.PI / 180;
    placement = AssemblyFrame(config.binX(binIndex), config.binY() * Math.cos(radians) - 18 * Math.sin(radians),
      config.shelfZ(shelfIndex) + config.binY() * Math.sin(radians) + 18 * Math.cos(radians), Math.sin(radians / 2), 0,
      0, Math.cos(radians / 2));
    indicatorId = config.indicatorId(shelfIndex, binIndex, prefix);
    indicatorPlacement = AssemblyFrames.translation(config.binX(binIndex),
      config.indicatorY(),
      config.shelfZ(shelfIndex) + 5);
    allowedContainerWidth = config.binWidth;
    allowedContainerDepth = config.binDepth;
    allowedContainerHeight = config.binHeight;
  }
}

/** Composes one rack, its shelves, bins, indicators, frame, and feet. */
class StorageRackFixture extends MachineAssembly {
  public final frame:RackFrameFixture;
  public final shelf:ShelfAssemblyFixture;
  public final bin:StorageBinFixture;
  public final indicator:PickIndicatorFixture;
  public final foot:AdjustableFootFixture;
  final positionsList:Array<StoragePositionFixture>;

  public function new(public final config:PickingStationConfigFixture) {
    super();
    if (config == null) throw "Storage rack requires a configuration";
    frame = RackFrameFixture(config.rackWidth,
      config.rackDepth,
      config.rackHeight,
      PickingStationConfigFixture.FOOT_HEIGHT,
      config.shelfCount,
      config.shelfSpacing);
    shelf = ShelfAssemblyFixture(config.shelfWidth, config.shelfDepth, 18, config.shelfInclinationDegrees);
    bin = StorageBinFixture(config.binWidth, config.binDepth, config.binHeight, config.binWallThickness);
    indicator = PickIndicatorFixture();
    foot = AdjustableFootFixture();
    positionsList = [];
    for (shelfIndex in 1...config.shelfCount + 1) {
      for (binIndex in 1...config.binsPerShelf + 1) {
        positionsList.push(StoragePositionFixture(config, shelfIndex, binIndex));
      }
    }
    group("Storage rack");
    buildAssemblyMembers();
  }

  public function positions(prefix:String = "rack-01"):ReadonlyArray<StoragePositionFixture> {
    if (prefix == "rack-01") return positionsList;
    return [for (position in positionsList) StoragePositionFixture(config,
      position.shelfIndex, position.binIndex, prefix)];
  }

  public function instances(prefix:String = "rack-01"):Array<StationInstanceFixture> {
    final result:Array<StationInstanceFixture> = [{
      id: MachineAssembly.join(prefix, "frame"),
      label: "Rack extrusion frame",
      component: frame,
      pose: AssemblyFrames.translation(0, 0, 0)
    }];
    for (shelfIndex in 1...config.shelfCount + 1) {
      final shelfId = MachineAssembly.join(prefix, 'shelf-${twoDigits(shelfIndex)}');
      result.push({
        id: shelfId,
        label: 'Shelf ${twoDigits(shelfIndex)}',
        component: shelf,
        pose: AssemblyFrames.translation(0, 0, config.shelfZ(shelfIndex))
      });
    }
    for (position in positionsList) {
      final localId = positionLocalId(position);
      final binId = MachineAssembly.join(prefix, localId);
      result.push({id: binId, label: 'Storage bin ${binId}', component: bin, pose: position.placement});
      result.push({
        id: '$binId/indicator',
        label: 'Pick indicator ${binId}',
        component: indicator,
        pose: position.indicatorPlacement
      });
    }
    final x = config.rackWidth / 2 - PickingStationConfigFixture.FRAME_SIZE / 2;
    final y = config.rackDepth / 2 - PickingStationConfigFixture.FRAME_SIZE / 2;
    for (corner in [
      {name: "front-left", x: -x, y: -y},
      {name: "front-right", x: x, y: -y},
      {name: "back-left", x: -x, y: y},
      {name: "back-right", x: x, y: y}
    ]) {
      result.push({
        id: MachineAssembly.join(prefix, 'feet/${corner.name}'),
        label: 'Adjustable foot ${corner.name}',
        component: foot,
        pose: AssemblyFrames.translation(corner.x, corner.y, 0)
      });
    }
    return result;
  }

  function buildAssemblyMembers():Void {
    addComponent("frame", frame);
    for (shelfIndex in 1...config.shelfCount + 1) {
      addComponent('shelf-${twoDigits(shelfIndex)}',
        shelf,
        AssemblyFrames.translation(0, 0, config.shelfZ(shelfIndex)));
    }
    for (position in positionsList) {
      final id = positionLocalId(position);
      addComponentAt(InstancePath.of(id), bin, position.placement);
      addComponentAt(InstancePath.of('$id/indicator'), indicator, position.indicatorPlacement);
    }
    final x = config.rackWidth / 2 - PickingStationConfigFixture.FRAME_SIZE / 2;
    final y = config.rackDepth / 2 - PickingStationConfigFixture.FRAME_SIZE / 2;
    for (corner in [
      {name: "front-left", x: -x, y: -y},
      {name: "front-right", x: x, y: -y},
      {name: "back-left", x: -x, y: y},
      {name: "back-right", x: x, y: y}
    ]) {
      addComponentAt(InstancePath.of('feet/${corner.name}'),
        foot,
        AssemblyFrames.translation(corner.x, corner.y, 0));
    }
    addBomItem(SocketHeadCapScrew.metric("M5", 12).bom, config.shelfCount * 4);
  }

  static function positionLocalId(position:StoragePositionFixture):String
    return 'shelf-${twoDigits(position.shelfIndex)}/bin-${twoDigits(position.binIndex)}';

  static function twoDigits(value:Int):String return value < 10 ? "0" + value : '$value';
}

/** One rack plus one adjacent operator bench, derived from station parameters. */
class PickingStationFixture {
  public final config:PickingStationConfigFixture;
  public final rack:StorageRackFixture;
  public final bench:OperatorBenchFixture;
  final benchX:Float;

  public function new(?config:PickingStationConfigFixture) {
    this.config = config ?? PickingStationConfigFixture.defaults();
    rack = StorageRackFixture(this.config);
    bench = OperatorBenchFixture("PICK-STATION-OPERATOR-BENCH", this.config.benchWidth, this.config.benchDepth,
      this.config.benchHeight);
    benchX = this.config.rackWidth / 2 + this.config.benchWidth / 2 + 180;
  }

  public function storagePositions():ReadonlyArray<StoragePositionFixture> return rack.positions();

  public function instances():Array<StationInstanceFixture> {
    final result = rack.instances();
    result.push({
      id: "operator-bench",
      label: "Operator bench",
      component: bench,
      pose: AssemblyFrames.translation(benchX, 0, 0)
    });
    return result;
  }

  /** The station's physical inventory, including hardware without a placed model. */
  public function assembly():MachineAssembly {
    final result = MachineAssembly();
    result.group("Picking station");
    result.include("rack", rack);
    result.addComponent("operator-bench", bench, AssemblyFrames.translation(benchX, 0, 0));
    result.addBomItem(SocketHeadCapScrew.metric("M5", 12).bom, 4);
    return result;
  }

  public function billOfMaterials():Bom return assembly().billOfMaterials();

  public function componentByInstanceId(id:String):StationInstanceFixture {
    for (entry in instances()) {
      if (entry.id == id) return entry;
    }
    throw 'Unknown picking-station instance "$id"';
  }
}
