package bimkit.ui;

import archkit.ServiceEdit;
import archkit.ServiceLayout.ServiceRoutes;
import bimkit.ui.FloorPlanEdit.PlanFrame;
import std.Observable;

/** What the Services tool draws next. Every open building shares the settings, and one of them holds the open route. */
class ServiceToolState implements Observable {
  public static final shared = ServiceToolState();

  /** The systems that the tool offers, with their names. */
  public static final SYSTEMS:Array<{id:String, name:String}> = [
    {id: "cold", name: "Cold water"},
    {id: "hot", name: "Hot water"},
    {id: "waste", name: "Waste"},
    {id: "extract", name: "Extract"},
    {id: "electrical", name: "Electrical"},
    {id: "telecom", name: "Telecom"},
    {id: "rain", name: "Rainwater"}
  ];

  public private(set) var system:String = "cold";
  public var diameterText:String = "20";
  public var elevationText:String = "2400";
  public private(set) var waypoints:Array<{x:Int, y:Int}> = [];

  /** The building and storey that `waypoints` belong to. */
  var owner:Null<ArchitectureSession>;
  var levelId:String = "";

  function new() {}

  /** Takes the usual size and height of the system. Drains start low and the others run below the ceiling. */
  public function choose(next:String):Void {
    system = next;
    diameterText = '${ServiceEdit.defaultDiameterMm(next)}';
    elevationText = ServiceEdit.falls(next) ? "200" : "2400";
  }

  /** Where a route of the chosen system starts. Power and telecom come from the one source of the building. */
  public function startHint(plan:archkit.Plan):String {
    final source = ServiceEdit.source(system);
    if (source == "") return "Click the start of the route";
    return routesOf(plan)?.points?.exists(p -> p.device == source) ?? false
      ? 'Start at the $source or at a point that it feeds' : 'Click where the $source goes, then route from it';
  }

  /** The corners of the open route on the storey that `editor` shows. */
  public function draft(editor:ArchitectureSession):Array<{x:Int, y:Int}>
    return owns(editor) ? waypoints : [];

  function owns(editor:ArchitectureSession):Bool
    return owner == editor && levelId == editor.plan.levels[editor.floorIndex].id;

  public function add(editor:ArchitectureSession, x:Int, y:Int):Void {
    waypoints = draft(editor).concat([{x: x, y: y}]);
    owner = editor;
    levelId = editor.plan.levels[editor.floorIndex].id;
  }

  public function back(editor:ArchitectureSession):Void {
    if (owns(editor)) waypoints = waypoints.slice(0, -1);
  }

  public function clear():Void {
    waypoints = [];
    owner = null;
    levelId = "";
  }

  /** Where the pointer puts the next corner. The points of the storey come before walls, guides and the grid. */
  public function target(editor:ArchitectureSession, frame:PlanFrame, px:Float, py:Float):archkit.PolygonSnap {
    final x = frame.view.worldX(px);
    final y = frame.view.worldY(py);
    final snap = editor.camera.snap;
    final routes = snap ? routesOf(editor.plan) : null;
    if (routes != null) {
      final node = PlanHandles.pickNode(routes, frame, px, py);
      if (node != null) return archkit.PolygonSnap(Math.round(node.x), Math.round(node.y), "Service point");
    }
    // Two corners are enough for alignment, and a third would offer to close the route like an outline.
    final recent = draft(editor).slice(-2);
    return archkit.PolygonSnap.pick(frame.level, x, y, frame.view.scale, snap ? 100 : 1,
      {draft: recent, guides: frame.guides});
  }

  /** The routes of a plan, or null when it has no service points. */
  public static function routesOf(plan:archkit.Plan):Null<ServiceRoutes>
    return switch archkit.ServiceLayout.routes(plan) {
      case Ok(routes): routes.points.length == 0 ? null : routes;
      case Err(_): null;
    };

  /** Adds the open route to the building as one edit and selects it. A refusal is reported in the plan. */
  public function finish(editor:ArchitectureSession):Void {
    final corners = draft(editor);
    if (corners.length < 2) {
      editor.reportPreviewError("Click two or more points first");
      return;
    }
    final diameter = PlanCreation.dimension(diameterText.trim());
    if (diameter <= 0) {
      editor.reportPreviewError("Enter a positive diameter in mm");
      return;
    }
    final height = switch Int.parse(elevationText.trim()) {
      case Ok(mm): mm;
      case Err(_):
        editor.reportPreviewError("Enter the height above the floor in whole mm");
        return;
    };
    switch ServiceEdit.addPolylineRun(editor.plan, levelId, system, diameter, height, corners) {
      case Err(reason): editor.reportPreviewError(reason);
      case Ok(drawn):
        if (!editor.create(Ok(drawn.plan))) return;
        clear();
        editor.code.localRoom = "";
        _ = editor.currentScene().select(PlanHandles.runSceneId(drawn.runId));
    }
  }
}
