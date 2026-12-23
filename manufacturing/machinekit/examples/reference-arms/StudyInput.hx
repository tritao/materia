/** Arrays a reference-arm study reads from its JSON inputs; a missing one is refused by name, where it is read. */
class StudyInput {
  public static function rows(value:Null<Array<Dynamic>>, name:String):Array<Dynamic> {
    if (value == null) throw "Study input lacks " + name;
    return value;
  }
  public static function numbers(value:Null<Array<Float>>, name:String):Array<Float> {
    if (value == null) throw "Study input lacks " + name;
    return value;
  }
  public static function table(value:Null<Array<Array<Float>>>, name:String):Array<Array<Float>> {
    if (value == null) throw "Study input lacks " + name;
    return value;
  }
}
