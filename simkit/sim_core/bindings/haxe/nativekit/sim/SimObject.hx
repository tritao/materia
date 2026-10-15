package nativekit.sim;

import NativeKitSim;

/** One environment body owned by a session. */
class SimObject {
    final session:SimSession;
    public final handle:nksim_object;
    public final motion:MotionType;
    /** The collision shape the object was created with. */
    public final shape:SimShape;

    @:allow(SimSession)
    private function new(session:SimSession, handle:nksim_object, motion:MotionType, shape:SimShape) {
        this.session = session;
        this.handle = handle;
        this.motion = motion;
        this.shape = shape;
    }

    /** Borrowed handle of the physical body, for matching captured contact participants. */
    public function nativeBody():nksim_body {
        var result = NativeKitSim.nksim_session_get_object_body(session.nativeHandle(), handle);
        SimWorld.check(result.status, "object.nativeBody");
        return result.out_body;
    }

    /** Moves a kinematic object for the next tick, while stopped or running. */
    public function drive(pose:SimPose):Void
        SimWorld.check(NativeKitSim.nksim_session_drive_object(session.nativeHandle(), handle,
            pose.toNative()), "object.drive");

    /** Moves the object at rest while stopped; the pose becomes its reset pose. */
    public function teleport(pose:SimPose):Void
        SimWorld.check(NativeKitSim.nksim_session_teleport_object(session.nativeHandle(), handle,
            pose.toNative()), "object.teleport");

    /** Places a free dynamic object on the next physics tick and clears its velocity. */
    public function setPoseForNextTick(pose:SimPose):Void
        session.setObjectPoseForNextTick(this, pose);

    /** Whether this free dynamic body intersects an oriented volume. */
    public function overlapsVolume(pose:SimPose, halfExtents:Array<Float>):Bool
        return session.objectOverlapsVolume(this, pose, halfExtents);

    /** Changes this dynamic body's inertial mass without teleporting it. */
    public function setMass(mass:Float):Void
        session.setObjectMass(this, mass);

    /** Removes the object while stopped. */
    public function dispose():Void
        SimWorld.check(NativeKitSim.nksim_session_destroy_object(session.nativeHandle(), handle),
            "object.dispose");
}
