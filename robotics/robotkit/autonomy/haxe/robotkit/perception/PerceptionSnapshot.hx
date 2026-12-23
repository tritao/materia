package robotkit.perception;

import std.collections.ReadonlyArray;



/** Immutable semantic values produced from a batch of sensor frames. */
class PerceptionSnapshot {
  final detectionValues:Array<Detection>;
  final obstacleValues:Array<Obstacle>;
  final palletValues:Array<Pallet>;
  final dockingValues:Array<DockingTarget>;
  final free:Null<FreeSpaceView>;

  public function new(?detections:ReadonlyArray<Detection>,
      ?obstacles:ReadonlyArray<Obstacle>,
      ?pallets:ReadonlyArray<Pallet>,
      ?dockingTargets:ReadonlyArray<DockingTarget>,
      ?freeSpace:FreeSpaceView) {
    free = freeSpace;
    detectionValues = detections == null ? [] : detections.copy();
    obstacleValues = obstacles == null ? [] : obstacles.copy();
    palletValues = pallets == null ? [] : pallets.copy();
    dockingValues = dockingTargets == null ? [] : dockingTargets.copy();
    for (value in detectionValues) if (value == null) throw "Perception detections cannot be null";
    for (value in obstacleValues) if (value == null) throw "Perception obstacles cannot be null";
    for (value in palletValues) if (value == null) throw "Perception pallets cannot be null";
    for (value in dockingValues) if (value == null) throw "Perception docking targets cannot be null";
  }

  /** The places the sensors see through, when they report it; null when they do not. */
  public function freeSpace():Null<FreeSpaceView> return free;
  public function detections():ReadonlyArray<Detection> return detectionValues;
  public function obstacles():ReadonlyArray<Obstacle> return obstacleValues;
  public function pallets():ReadonlyArray<Pallet> return palletValues;
  public function dockingTargets():ReadonlyArray<DockingTarget> return dockingValues;
}
