import nativekit.scene.Scene;
import nativekit.scene.Transform;
import nativekit.sim.JointType;
import nativekit.sim.MujocoSimWorld;
import nativekit.sim.MotionType;
import nativekit.sim.SimWrench;
import nativekit.sim.SimSession;
import nativekit.sim.SimPose;

/** Runtime smoke for the typed MuJoCo world façade and shared Sim API. */
class MujocoBindingRuntime {
    static function main():Int {
        var scene = Scene.create();
        var transaction = scene.beginTransaction();
        var floorNode = transaction.createNode();
        var node = transaction.createNode();
        transaction.setTransform(floorNode, Transform.identity());
        transaction.setTransform(node, Transform.identity().translated(0.0, 0.0, 2.0));
        var initialChanges = transaction.commitWithChanges();
        initialChanges.dispose();

        var world = MujocoSimWorld.create(scene, {
            timestep: 0.01,
            physicsSubsteps: 2,
            gravity: [0.0, 0.0, -9.81]
        });
        var floorShape = world.createShapePlane(0.0, 0.0, 1.0, 0.0);
        var shape = world.createShapeBox(0.25, 0.25, 0.25);
        var floor = world.createBody(floorNode, MotionType.Static, 0.0, floorShape);
        var body = world.createBody(node, MotionType.Dynamic, 1.0, shape);
        var initialSession = new SimSession(scene, world.nativeHandle());
        var initialFrame = initialSession.capture();
        var freeLoad = initialFrame.contactWrenchOn(body.nativeHandle());
        if (!initialFrame.contactWrenchesAvailable() || freeLoad == null || freeLoad.forceZ != 0 || freeLoad.torqueX != 0)
            throw "A supported free-flight body has measured zero contact load";
        initialFrame.dispose(); initialSession.dispose();
        for (index in 0...300) {
            var step = world.step();
            if (index == 0 && (haxe.Int64.toInt(step.stepIndex) != 1 ||
                    step.physicsSubsteps != 2 || step.simulationTime <= 0.0))
                return 1;
            step.sceneChanges.dispose();
        }

        var state = body.state();
        if (state.z <= 0.1 || state.z >= 0.6 || Math.abs(state.linearVelocityZ) >= 0.2)
            return 2;
        var snapshot = world.snapshot();
        if (snapshot.bodyCount() != 2)
            return 3;
        var total = new SimWrench(0, 0, 0, 0, 0, 0);
        if (snapshot.contactCount() == 0) throw "A resting body needs measured contacts";
        var first = snapshot.contactAt(0);
        for (i in 0...snapshot.contactCount()) {
            var contact = snapshot.contactAt(i);
            if (!contact.active || contact.wrenchOnB == null) throw "An active MuJoCo contact needs its solver wrench";
            var wrench = contact.wrenchOn(body.nativeHandle(), [state.x, state.y, state.z]);
            if (wrench == null) throw "A resting body needs available force feedback";
            total = total.plus(wrench);
            var reaction = contact.wrenchOn(floor.nativeHandle(), [state.x, state.y, state.z]);
            if (reaction == null || Math.abs(reaction.forceZ + wrench.forceZ) > 1e-10 ||
                    Math.abs(reaction.torqueX + wrench.torqueX) > 1e-10)
                throw "Contact action and reaction must be opposite about the same origin";
        }
        if (Math.abs(total.forceZ - 9.81) > 0.02 || Math.abs(total.torqueX) > 0.01 || Math.abs(total.torqueY) > 0.01)
            throw "Captured contact loads must balance the body's weight about its centre";
        var later = world.step(); later.sceneChanges.dispose();
        var retainedLoad = snapshot.contactAt(0).wrenchOnB, firstLoad = first.wrenchOnB;
        if (retainedLoad == null || firstLoad == null || retainedLoad.forceZ != firstLoad.forceZ)
            throw "Snapshot contact loads must not change after a later tick";
        var session = new SimSession(scene, world.nativeHandle());
        session.step();
        var frame = session.capture();
        if (frame.contactCount() == 0 || frame.simulationTime() <= 0) throw "Session frames must expose captured contact feedback";
        var contact = frame.contactAt(0), load = contact.wrenchOnB;
        if (load == null) throw "Frame contact feedback lost its measured load";
        var bodyLoad = frame.contactWrenchOn(body.nativeHandle());
        if (bodyLoad == null || Math.abs(bodyLoad.forceZ - 9.81) > 0.02)
            throw "Frame aggregation must retain the complete contact wrench";
        frame.dispose(); session.dispose();
        var refused = false;
        try frame.contactAt(0) catch (_:Dynamic) refused = true;
        if (!refused) throw "Disposed contact frames must be rejected";
        snapshot.dispose();
        // A wrench is a value: origin translation and action/reaction do not need live native handles.
        var shifted = new SimWrench(0, 0, 10, 1, 2, 3).shifted(0.1, 0.2, 0.3);
        if (shifted.torqueX != 3 || shifted.torqueY != 1 || shifted.torqueZ != 3)
            throw "Torque origin translation must use r cross force";
        var opposite = shifted.opposite();
        if (opposite.forceZ != -10 || opposite.torqueX != -3) throw "Wrench reaction must reverse force and torque";

        body.dispose();
        floor.dispose();
        shape.dispose();
        floorShape.dispose();
        world.dispose();

        var jointTransaction = scene.beginTransaction();
        var baseNode = jointTransaction.createNode();
        var armNode = jointTransaction.createNode();
        jointTransaction.setTransform(baseNode, Transform.identity());
        jointTransaction.setTransform(armNode,
            Transform.identity().translated(1.0, 0.0, 0.0));
        var jointChanges = jointTransaction.commitWithChanges();
        jointChanges.dispose();

        var jointWorld = MujocoSimWorld.create(scene, {
            timestep: 0.01,
            physicsSubsteps: 1,
            gravity: [0.0, 0.0, 0.0]
        });
        var armShape = jointWorld.createShapeBox(0.1, 0.1, 0.5);
        var base = jointWorld.createBody(baseNode, MotionType.Static, 0.0);
        var arm = jointWorld.createBody(armNode, MotionType.Dynamic, 1.0, armShape);
        if (base.nativeHandle() == arm.nativeHandle()) throw "Joint fixture reused a body handle";
        var joint = jointWorld.createJoint(JointType.Revolute, base, arm, new SimPose(1, 0, 0));
        joint.setTargetPosition(0.2, 20.0);
        for (index in 0...20) {
            var step = jointWorld.step();
            step.sceneChanges.dispose();
        }
        if (joint.state().position <= 0.0)
            return 4;

        joint.dispose();
        arm.dispose();
        base.dispose();
        armShape.dispose();
        jointWorld.dispose();
        scene.dispose();
        return 42;
    }
}
