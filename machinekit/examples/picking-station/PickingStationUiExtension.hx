import pickingstation.PickingScenario;
import pickingstation.PickingScenario.PickingActionResult;
import pickingstation.PickingScenario.PickingScenarioStatus;

import std.json.JsonObject;
import std.json.JsonValue;

/** Project-owned implementation of Materia's project-ui v1 action protocol. */
class PickingStationUiExtension {
  public static function render(request:JsonObject):{
    protocol:String,
    panel:{
      title:String,
      rows:Array<{key:String, text:String}>,
      actionAfter:Int,
      actions:Array<{id:String, label:String, enabled:Bool}>
    },
    colours:Array<{id:String, r:Float, g:Float, b:Float}>,
    selectScene:Null<String>
  } {
    var protocol = switch request.field("protocol") {
      case Text(v): v;
      case _: throw "Unsupported project UI request";
    };
    if (protocol != "materia.project-ui.v1") throw "Unsupported project UI request";
    var scenario = new PickingScenario();
    var events:Array<JsonValue> = switch request.field("actions") {
      case List(items): items;
      case _: throw "Project UI request needs actions";
    };
    var requestedSelection:Null<String> = null;
    for (entry in events) {
      var event = entry.asObject();
      if (event == null) throw "Project UI event must be an object";
      var kind = switch event.field("kind") {
        case Text(v): v;
        case _: throw "Project UI event needs a string kind";
      };
      var id:Null<String> = switch event.field("id") {
        case Text(v): v;
        case null | Null: null;
        case _: throw "Project UI event id must be a string";
      };
      switch (kind) {
        case "action":
          if (id == null) throw "Project UI action needs an id";
          var result:PickingActionResult = switch (id) {
            case "start-order":
              scenario.start();
            case "confirm-pick":
              scenario.confirmPick();
            case "reset-fixture":
              scenario.reset();
            default:
              throw 'Unknown picking action "$id"';
          };
          requestedSelection = result.accepted ? "scene" : null;
        case "select":
          requestedSelection = null;
          if (id != null && id.startsWith("project:")) {
            var positionId = id.substr("project:".length);
            if (positionId.endsWith("/indicator")) positionId = positionId.substr(0,
              positionId.length - "/indicator".length);
            for (position in scenario.station.storagePositions()) if (position.id == positionId) {
              scenario.selectBin(positionId);
              requestedSelection = "scene";
            }
          }
        default:
          throw 'Unknown project UI event "$kind"';
      }
    }
    var state = scenario.state();
    var rows:Array<{key:String, text:String}> = [
      {key: "status", text: "Status: " + '${state.status}'},
      {key: "sku", text: state.currentSku == null ? "No active pick" : 'SKU: ${state.currentSku}'},
      {key: "quantity", text: state.currentSku == null ? "" : 'Pick quantity: ${state.requestedQuantity}'},
      {key: "source", text: state.sourcePositionId == null ? "" : 'Source: ${state.sourcePositionId}'},
      {
        key: "progress",
        text: 'Progress: ${state.completedLines}/${state.totalLines} lines · ${scenario.totalPickedQuantity()} units'
      },
      {key: "feedback", text: shortFeedback(state.status, state.feedback)},
      {
        key: "selected",
        text: state.selectedPositionId
          == null ? "Select the highlighted bin." : "Selected: " + compactPosition(state.selectedPositionId)
      }
    ];
    for (position in scenario.station.storagePositions()) rows.push({
      key: "stock-" + position.id,
      text: '${compactPosition(position.id)} · ${scenario.skuAt(position.id)} · ${scenario.quantityAt(position.id)} available'
    });
    rows.push({key: "manufacturing", text: "Cut planning below: sheet blanks and plan."});
    var colours:Array<{id:String, r:Float, g:Float, b:Float}> = [];
    var target = scenario.highlightedPositionId(), shortage = scenario.status == Shortage;
    for (position in scenario.station.storagePositions()) {
      var active = position.id == target;
      colours.push({
        id: "project:" + position.id,
        r: active ? 1.0 : 0.24,
        g: active ? 0.70 : 0.34,
        b: active ? 0.16 : 0.43
      });
      colours.push({
        id: "project:" + position.indicatorId,
        r: active ? (shortage ? 0.96 : 0.16) : 0.24,
        g: active ? (shortage ? 0.20 : 0.92) : 0.34,
        b: active ? (shortage ? 0.15 : 0.26) : 0.43
      });
    }
    return {
      protocol: "materia.project-ui.v1",
      panel: {
        title: "VIRTUAL PICKING STATION",
        rows: rows,
        actionAfter: 6,
        actions: [
          {id: "start-order", label: "Start order", enabled: state.status == Idle},
          {id: "confirm-pick", label: "Confirm pick", enabled: state.status == Running},
          {id: "reset-fixture", label: "Reset fixture", enabled: true}
        ]
      },
      colours: colours,
      selectScene: requestedSelection
    };
  }

  static function compactPosition(id:String):String {
    var parts = id.split("/");
    return parts.length < 3
      ? id : "S" + (switch Int.parse(parts[1].substr(6).trim()) {
        case Ok(v): '$v';
        case Err(_): "null";
      }) + "/B" + (switch Int.parse(parts[2].substr(4).trim()) {
      case Ok(v): '$v';
      case Err(_): "null";
    });
  }

  static function shortFeedback(status:PickingScenarioStatus, feedback:String):String {
    if (status == Shortage || status == Complete || status == Idle) return feedback;
    if (feedback.startsWith("Wrong bin")) return "Wrong bin. Quantities unchanged.";
    if (feedback.startsWith("Correct bin")) return "Correct bin. Press Confirm pick.";
    if (feedback.startsWith("Select")) return feedback;
    return "Select highlighted bin, then confirm.";
  }
}
