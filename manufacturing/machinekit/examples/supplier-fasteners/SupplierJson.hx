/** Fields a supplier document must carry, read out of its JSON: a missing one is named instead of passed on as null. */
class SupplierJson {
  public static function text(value:Null<String>, field:String):String {
    if (value == null) throw missing(field);
    return value;
  }

  public static function texts(value:Null<Array<String>>, field:String):Array<String> {
    if (value == null) throw missing(field);
    return value;
  }

  public static function numbers(value:Null<Array<Float>>, field:String):Array<Float> {
    if (value == null) throw missing(field);
    return value;
  }

  public static function rows(value:Null<Array<Dynamic>>, field:String):Array<Dynamic> {
    if (value == null) throw missing(field);
    return value;
  }

  static function missing(field:String):String return 'Supplier data has no "$field"';
}
