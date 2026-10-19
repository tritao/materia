import nativekit.scene.Scene;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.SimSession;
import nativekit.sim.SimulationFidelity;

/** Construction-time fidelity survives shared ownership, ticks and reset. */
class SimulationFidelityRuntime {
    static function main():Int {
        var scene = Scene.create();
        for (explicit in [false, true]) {
            var options:nativekit.sim.SimWorldOptions = {timestep: 0.01};
            if (explicit) options.fidelity = SimulationFidelity.Physical;
            var world = MujocoSimWorld.create(scene, options);
            var first = new SimSession(scene, world.nativeHandle());
            var second = new SimSession(scene, world.nativeHandle());
            if (!physical(first) || !physical(second)) return 1;
            second.dispose();
            first.step();
            first.reset();
            if (!physical(first) || first.simulationTime() != 0.0) return 2;
            first.dispose();
            world.dispose();
        }
        for (level in [SimulationFidelity.Kinematic, SimulationFidelity.Test]) {
            var rejected = false;
            try {
                var unsupported = MujocoSimWorld.create(scene, {fidelity: level});
                unsupported.dispose();
            } catch (_:Dynamic) { rejected = true; }
            if (!rejected) return 3;
        }
        var idealWorld = MujocoSimWorld.create(scene, {fidelity: SimulationFidelity.Ideal});
        var idealSession = new SimSession(scene, idealWorld.nativeHandle());
        var layers = idealSession.modelLayers;
        if (idealSession.fidelity != SimulationFidelity.Ideal || !layers.dynamics || !layers.contacts ||
            layers.driveEffects || layers.testDynamics) return 4;
        idealSession.step(); idealSession.reset();
        if (idealSession.fidelity != SimulationFidelity.Ideal) return 5;
        idealSession.dispose(); idealWorld.dispose();
        var rejectedModel=false;
        try nativekit.sim.SimulationAcceptance.run("model world rejection",nativekit.sim.SimulationRequirement.Model,() -> {
            var invalid=MujocoSimWorld.create(scene);
            invalid.dispose();
        }) catch (_:Dynamic) rejectedModel=true;
        if (!rejectedModel) return 6;
        var rejectedLower=false;
        try nativekit.sim.SimulationAcceptance.run("force needs Physical",nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Physical,false),() -> {
            var invalid=MujocoSimWorld.create(scene,{fidelity:SimulationFidelity.Ideal});
            invalid.dispose();
        }) catch (_:Dynamic) rejectedLower=true;
        if (!rejectedLower) return 7;
        nativekit.sim.SimulationAcceptance.run("restored world scope",nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Ideal,false),() -> {
            var valid=MujocoSimWorld.create(scene,{fidelity:SimulationFidelity.Ideal});
            valid.dispose();
        });
        nativekit.sim.SimulationAcceptance.run("worker Physical evidence",
            nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Physical,false),
            () -> inWorker(() -> ownedWorld(SimulationFidelity.Physical)));
        if (!rejectWorker(nativekit.sim.SimulationRequirement.Model,SimulationFidelity.Physical,"Model-only check")) return 8;
        if (!rejectWorker(nativekit.sim.SimulationRequirement.AtLeast(SimulationFidelity.Physical,false),
            SimulationFidelity.Ideal,"requires Physical, got Ideal")) return 9;
        scene.dispose();
        return 42;
    }

    static function ownedWorld(level:SimulationFidelity):Void {
        var scene=Scene.create();
        try {
            var world=MujocoSimWorld.create(scene,{fidelity:level});
            world.dispose();
        } catch (error:Dynamic) { scene.dispose(); throw error; }
        scene.dispose();
    }

    static function inWorker(body:Void->Void):Void {
        var finished=new sys.thread.Lock();
        var problem:Dynamic=null;
        sys.thread.Thread.create(nativekit.sim.SimulationAcceptance.bindCurrentScope(() -> {
            try body() catch (error:Dynamic) problem=error;
            finished.release();
        }));
        if (!finished.wait(30.0)) throw "Fidelity worker timed out";
        if (problem!=null) throw problem;
    }

    static function rejectWorker(requirement:nativekit.sim.SimulationRequirement,level:SimulationFidelity,message:String):Bool {
        try nativekit.sim.SimulationAcceptance.run("worker admission",requirement,
            () -> inWorker(() -> ownedWorld(level)))
        catch (error:Dynamic) return Std.string(error).indexOf(message)>=0;
        return false;
    }

    static function physical(session:SimSession):Bool {
        var layers = session.modelLayers;
        return session.fidelity == SimulationFidelity.Physical &&
            layers.dynamics && layers.contacts && layers.driveEffects && !layers.testDynamics;
    }
}
