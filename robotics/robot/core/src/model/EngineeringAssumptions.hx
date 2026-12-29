package materia.robot.model;

/** An assumption names the quantity it affects, so findings report only relevant inputs. */
typedef QuantityAssumption = materia.hardware.HardwareAssumption.QuantityAssumption;

class EngineeringAssumptions {
  public static function add(values:Array<QuantityAssumption>, quantity:String, label:String):Void {
    for (value in values) {
      if (value.quantity == quantity && value.label == label) return;
    }
    values.push({quantity: quantity, label: label});
  }

  public static function merge(target:Array<QuantityAssumption>,
      source:Array<QuantityAssumption>):Void for (value in source) add(target,
    value.quantity,
    value.label);

  public static function labels(values:Array<QuantityAssumption>, quantities:Array<String>):Array<String> {
    final result:Array<String> = [];
    for (value in values) {
      if (quantities.contains(value.quantity)
        && !result.contains(value.label)) {
        result.push(value.label);
      }
    }
    std.Comparison.sort(result);
    return result;
  }
}
