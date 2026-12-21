#!/usr/bin/env python3
"""Authentication and independent observe/command/deployment grants over real TCP."""
import socket
import threading
import sys
import time
from stalled_controller import PROTOCOL_VERSION, read_frame, send_frame


def hello(sock, identity, token, role):
    send_frame(sock, threading.Lock(), 1, {
        1: PROTOCOL_VERSION, 2: "authorization-test", 3: "", 4: role, 5: [],
        6: identity, 7: token,
    })
    for _ in range(20):
        kind, session, _, value, _ = read_frame(sock)
        if kind in (2, 11):
            return kind, session, value
    raise AssertionError("No handshake result")


def main(port):
    for identity, token, role in [
        ("", "", "observer"),
        ("unknown", "robotkit-test-observer-token-0001", "observer"),
        ("test-observer", "wrong-token-000000000000", "observer"),
        ("test-observer", "robotkit-test-observer-token-0001", "controller"),
        ("test-controller", "robotkit-test-controller-token-0001", "deployment"),
    ]:
        with socket.create_connection(("127.0.0.1", port), timeout=5) as sock:
            sock.settimeout(5)
            kind, _, value = hello(sock, identity, token, role)
            assert kind == 11 and value[2] in (401, 403), (identity, role, kind, value)
    for identity, role, permissions in [
        ("test-observer", "observer", ["observe"]),
        ("test-deployer", "deployment", ["observe", "deployment"]),
    ]:
        with socket.create_connection(("127.0.0.1", port), timeout=5) as sock:
            sock.settimeout(5)
            token = "robotkit-test-" + ("observer" if role == "observer" else "deployer") + "-token-0001"
            kind, session, value = hello(sock, identity, token, role)
            assert kind == 2 and value[9] == identity and value[10] == permissions and not value[5], value
            send_frame(sock, threading.Lock(), 7, {}, session, sequence=1)
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                kind, _, _, reply, _ = read_frame(sock)
                if kind == 11:
                    assert reply[2] == 403, reply
                    break
            else:
                raise AssertionError("Observe/deploy identity accepted a command")
            # An observer cannot change deployment, and even a deployer cannot supply a path.
            send_frame(sock, threading.Lock(), 20, {1: "../../unauthorized.json"}, session, sequence=2)
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline:
                kind, _, _, value, _ = read_frame(sock)
                if kind == 11:
                    assert value[2] == 403, value
                    break
            else:
                raise AssertionError("Unauthorized deployment accepted")

    # Unauthenticated Stop before Hello must be rejected with 401.
    with socket.create_connection(("127.0.0.1", port), timeout=5) as sock:
        sock.settimeout(5)
        send_frame(sock, threading.Lock(), 12, {1: 1, 2: "unauthenticated", 3: True}, 0, sequence=1)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            kind, _, _, reply, _ = read_frame(sock)
            if kind == 11:
                assert reply[2] == 401, reply
                break
        else:
            raise AssertionError("Unauthenticated Stop was not rejected")

    # Authenticated controller: legacy JointTarget (kind 6) is removed (404),
    # and Stop/E-stop is accepted idempotently for stale sequences and non-owner sessions.
    with socket.create_connection(("127.0.0.1", port), timeout=5) as ctrl, \
         socket.create_connection(("127.0.0.1", port), timeout=5) as obs:
        ctrl.settimeout(5)
        obs.settimeout(5)
        kind, ctrl_session, welcome = hello(ctrl, "test-controller", "robotkit-test-controller-token-0001", "controller")
        assert kind == 2 and welcome[5], welcome
        robot_id = welcome[4]
        kind, obs_session, obs_welcome = hello(obs, "test-observer", "robotkit-test-observer-token-0001", "observer")
        assert kind == 2 and not obs_welcome[5], obs_welcome

        # Legacy single-target message (kind 6) is no longer supported.
        send_frame(ctrl, threading.Lock(), 6, {1: robot_id, 2: 0, 3: 1, 4: 0.0, 5: 1, 6: 0}, ctrl_session, sequence=1)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            kind, _, _, reply, _ = read_frame(ctrl)
            if kind == 11:
                assert reply[2] == 404, reply
                break
        else:
            raise AssertionError("Legacy JointTarget message was not rejected with 404")

        # Advance controller sequence via SafetyReset (kind 15) with sequence 5.
        send_frame(ctrl, threading.Lock(), 15, {1: robot_id}, ctrl_session, sequence=5)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            kind, _, _, state, _ = read_frame(ctrl)
            assert kind != 11, f"unexpected fault on safety reset: {state}"
            if kind == 5 and state.get(10) == 0:
                break
        else:
            raise AssertionError("Controller did not observe ready state after SafetyReset")

        # Stale-sequence E-stop (sequence 1 < 5) and duplicate normal Stop must be accepted idempotently
        # and the normal Stop must not downgrade the latched E-stop.
        send_frame(ctrl, threading.Lock(), 12, {1: robot_id, 2: "stale-seq-estop", 3: True}, ctrl_session, sequence=1)
        send_frame(ctrl, threading.Lock(), 12, {1: robot_id, 2: "dup-normal-stop", 3: False}, ctrl_session, sequence=1)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            kind, _, _, state, _ = read_frame(ctrl)
            assert kind != 11, f"stale/duplicate Stop was faulted: {state}"
            if kind == 5 and state.get(10) == 2:
                break
        else:
            raise AssertionError("Stale-sequence E-stop did not latch emergency stop")

        # Reset safety, then have the authenticated non-owner observer trigger E-stop.
        send_frame(ctrl, threading.Lock(), 15, {1: robot_id}, ctrl_session, sequence=6)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            kind, _, _, state, _ = read_frame(ctrl)
            assert kind != 11, f"unexpected fault on second safety reset: {state}"
            if kind == 5 and state.get(10) == 0:
                break
        else:
            raise AssertionError("Controller did not return to ready state")

        send_frame(obs, threading.Lock(), 12, {1: robot_id, 2: "observer-estop", 3: True}, obs_session, sequence=0)
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            kind, _, _, state, _ = read_frame(obs)
            assert kind != 11, f"authenticated non-owner Stop was faulted: {state}"
            if kind == 5 and state.get(10) == 2:
                break
        else:
            raise AssertionError("Authenticated non-owner E-stop did not latch emergency stop")

    print("robotd TCP authentication, deployment authorization, and idempotent stop passed")


if __name__ == "__main__":
    main(int(sys.argv[1]))
