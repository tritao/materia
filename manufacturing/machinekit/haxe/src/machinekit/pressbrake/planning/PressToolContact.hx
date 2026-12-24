package machinekit.pressbrake.planning;

import machinekit.pressbrake.ToolContactPrism;
import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Exact sections remain attached to a typed installed tooling owner. */
class PressToolContact {
  public final owner:PressCollisionOwner;
  final sections:Array<ToolContactPrism>;
  public function new(owner:PressCollisionOwner, prisms:Array<ToolContactPrism>) {
    switch owner {
      case Punch(_, _), Die(_, _):
      case _:
        throw new SheetDiagnosis("press.contact-owner", "Contact sections need a punch or die owner");
    }
    this.owner = owner;
    sections = prisms.copy();
  }
  public function prisms():ReadonlyArray<ToolContactPrism> return sections;
}
