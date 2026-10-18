package nativekit.sim;

import sys.thread.Tls;

/** Harness boundary for a declared acceptance case. `Model` means model/data only:
 * constructing a simulation is then an error. Mixed cases may explicitly retain
 * Test comparisons, but those observations never satisfy engineering minima. */
class SimulationAcceptance {
    static final current = new Tls<SimulationAcceptance>();
    final parent:Null<SimulationAcceptance>;
    final name:String;
    final minimum:Null<SimulationFidelity>;
    final diagnosticComparison:Bool;
    final observed:Array<SimulationFidelity> = [];

    function new(name:String, requirement:SimulationRequirement, parent:Null<SimulationAcceptance>) {
        this.parent=parent;
        if (requirement==null) throw "An explicit acceptance requirement is required";
        this.name=name;
        minimum=switch requirement { case Model: null; case AtLeast(level,_): level; };
        diagnosticComparison=switch requirement { case Model: false; case AtLeast(_,compare): compare; };
    }

    public static function observe(actual:SimulationFidelity):Void {
        var scope=current.value;
        while (scope!=null) {
            var required=scope.minimum;
            if (required==null) throw 'Model-only check "${scope.name}" constructed a ${SimulationCheck.label(actual)} session';
            if (!(actual==SimulationFidelity.Test && scope.diagnosticComparison))
                new SimulationCheck(scope.name,required,actual);
            if (scope.observed.indexOf(actual)<0) scope.observed.push(actual);
            scope=scope.parent;
        }
    }

    public static function run(name:String, requirement:SimulationRequirement, body:Void->Void):Void {
        var parent=current.value;
        var scope=new SimulationAcceptance(name,requirement,parent);
        current.value=scope;
        try body() catch (error:Dynamic) { current.value=parent; throw error; }
        current.value=parent;
        var minimum=scope.minimum;
        if (minimum!=null) {
            var satisfied=false;
            for (actual in scope.observed) if (SimulationCheck.supports(actual,minimum)) satisfied=true;
            if (!satisfied) throw 'Check "$name" produced no ${SimulationCheck.label(minimum)} evidence';
        }
        Sys.println("SIMULATION_ACCEPTANCE "+haxe.Json.stringify({name:name,
            minimum:minimum==null ? "Model" : SimulationCheck.label(minimum),
            observed:[for (actual in scope.observed) SimulationCheck.label(actual)]}));
    }
}
