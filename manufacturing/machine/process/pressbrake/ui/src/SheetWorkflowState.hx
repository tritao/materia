package materia.machine.pressbrake.ui;

import materia.sheet.SheetInventory;
import std.Observable;

/** Where an action's button is, and so where its result shows. */
internal enum SheetSection {
  Planning;
  Operations;
}

/** What the panel shows beside its actions for one opened inventory. */
internal class SheetWorkflowState implements Observable {

  /** The chosen plan and sheet. The first plan and nominal stock stand in for one that is not there. */
  public var planId = "";
  public var pieceId = "";
  public var operationsExpanded = false;
  public var section:SheetSection = Planning;
  public var message = "";
  public var failed = false;

  /** The measurements of the sheet being registered, as typed, while its form is open. */
  public var registering = false;
  public var sheetWidth = "";
  public var sheetHeight = "";
  public var sheetThickness = "";

  /** The plan and sheet whose finished cut waits for "Record cut". */
  public var confirming:Null<{planId:String, pieceId:String}> = null;

  public function new(public final path:String, public final inventory:SheetInventory) {}

  public function clear():Void {
    message = "";
    failed = false;
    confirming = null;
  }
}
