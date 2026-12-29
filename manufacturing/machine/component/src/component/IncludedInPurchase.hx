package materia.machine.component;
/** A physical subpart carried by the separately listed purchase, rather than ordered on its own. */
class IncludedInPurchase implements ComponentFacet {
  public function new(public final ownerPartNumber:String) {
    if (ownerPartNumber == null || ownerPartNumber == "") throw "Purchase owner required";
  }
  public function check(component:MachineComponent):Void {}
  public function describe():String return 'Included in purchase $ownerPartNumber';
  public static function of(component:MachineComponent):Null<IncludedInPurchase> {
    for (f in component.facets()) {
      if (f is IncludedInPurchase) return f;
    }
    return null;
  }
}
