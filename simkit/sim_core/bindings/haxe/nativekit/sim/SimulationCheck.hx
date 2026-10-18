package nativekit.sim;

/** One acceptance assertion bound to the concrete session that produced its
 * evidence. Test is diagnostic and cannot satisfy an engineering requirement.
 * Numeric enum values are deliberately not compared as an accuracy ordering. */
class SimulationCheck {
    public final name:String;
    public final minimum:SimulationFidelity;
    public final actual:SimulationFidelity;

    public function new(name:String, minimum:SimulationFidelity, actual:SimulationFidelity) {
        if (name == null || name.length == 0) throw "Simulation check needs a name";
        if (!supports(actual, minimum))
            throw 'Check "$name" requires ${label(minimum)}, got ${label(actual)}';
        this.name = name; this.minimum = minimum; this.actual = actual;
    }

    public static function supports(actual:SimulationFidelity, minimum:SimulationFidelity):Bool {
        return switch minimum {
            case Kinematic: actual == Kinematic || actual == Ideal || actual == Physical;
            case Ideal: actual == Ideal || actual == Physical;
            case Physical: actual == Physical;
            case Test: actual == Test;
            case _: false;
        };
    }

    public static function label(level:SimulationFidelity):String return switch level {
        case Kinematic: "Kinematic";
        case Ideal: "Ideal";
        case Physical: "Physical";
        case Test: "Test";
        case _: throw "Unknown simulation fidelity";
    };

    public function check(condition:Bool, detail:String):Void {
        if (!condition) throw '$name [${label(actual)}; minimum ${label(minimum)}]: $detail';
    }

    public function result():{name:String, minimum:String, actual:String}
        return {name:name, minimum:label(minimum), actual:label(actual)};
}
