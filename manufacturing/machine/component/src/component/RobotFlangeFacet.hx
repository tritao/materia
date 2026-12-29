package materia.machine.component;

/** Physical tool flange connector, independent of concrete robotics components. */
class RobotFlangeFacet implements ComponentFacet {
  public final connector:String;
  public function new(connector:String) this.connector = connector;
  public function check(component:MachineComponent):Void {
    component.connector(connector);
  }
  public function describe():String return 'robot flange $connector';
  public static function of(component:MachineComponent):Null<RobotFlangeFacet> {
    for (facet in component.facets()) {
      if (facet is RobotFlangeFacet) return facet;
    }
    return null;
  }
}
