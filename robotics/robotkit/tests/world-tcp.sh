#!/usr/bin/env bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
server_project="$repo_dir/robotics/robotkit/robotd/haxeon.toml"
client_project="$repo_dir/robotics/robotkit/tests/integration/haxeon.toml"
port="${ROBOTKIT_TEST_PORT:-17942}"
log_dir="$repo_dir/robotics/robotkit/tests/build"
server_log="$log_dir/world-tcp-server.log"
mkdir -p "$log_dir"

"$repo_dir/haxeon/scripts/haxeon" build --project "$server_project"
server_mode="--server --once"
client_mode="--camera-fixture"
server_mode="$server_mode --camera-fixture"
if [[ "${ROBOTKIT_TEST_SESSIONS:-0}" == "1" ]]; then
  server_mode="--server"
  client_mode="--sessions"
fi
if [[ "${ROBOTKIT_TEST_LEASE_TIMEOUT:-0}" == "1" ]]; then
  server_mode="--server"
  client_mode="--lease-timeout"
fi
if [[ "${ROBOTKIT_TEST_LOCAL_OWNER:-0}" == "1" ]]; then
  server_mode="--server --behavior=oscillate"
  client_mode="--local-owner"
fi
if [[ "${ROBOTKIT_TEST_BULK:-0}" == "1" ]]; then
  server_mode="--server --camera-fixture-stream --bulk-budget-bytes=1048576"
fi
if [[ "${ROBOTKIT_TEST_SUBSCRIPTIONS:-0}" == "1" ]]; then
  server_mode="--server --camera-fixture"
  client_mode="--subscriptions"
fi
if [[ "${ROBOTKIT_TEST_PERCEPTION:-0}" == "1" ]]; then
  server_mode="--server --perception-fixture-model=$repo_dir/robotics/robotkit/inference/tests/fixtures/detector.onnx"
  client_mode="--perception"
fi
if [[ "${ROBOTKIT_TEST_PERCEPTION_STALL:-0}" == "1" ]]; then
  server_mode="--server --perception-fixture-model=$repo_dir/robotics/robotkit/inference/tests/fixtures/detector.onnx --perception-stall-large"
  client_mode="--perception-stall"
fi
if [[ "${ROBOTKIT_TEST_MALFORMED_HELLO:-0}" == "1" ]]; then
  server_mode="--server"
fi
if [[ "${ROBOTKIT_TEST_AUTHENTICATION:-0}" == "1" ]]; then
  server_mode="--server"
fi
setsid stdbuf -oL -eL "$repo_dir/haxeon/scripts/haxeon" run --project "$server_project" -- \
  $server_mode --auth="$repo_dir/robotics/robotkit/tests/fixtures/authorization.json" --multi-joint --robot-id=42 --port="$port" >"$server_log" 2>&1 &
server_pid=$!
cleanup() {
  if kill -0 "$server_pid" 2>/dev/null; then
    kill -- "-$server_pid" 2>/dev/null || kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT

ready=0
for _ in $(seq 1 1200); do
  if python3 - "$port" <<'PY'
import socket
import sys

connection = socket.socket()
connection.settimeout(0.1)
try:
    connection.connect(("127.0.0.1", int(sys.argv[1])))
except OSError:
    sys.exit(1)
finally:
    connection.close()
PY
  then
    ready=1
    break
  fi
  if ! kill -0 "$server_pid" 2>/dev/null; then
    cat "$server_log"
    exit 1
  fi
  sleep 0.05
done

if [[ "$ready" != "1" ]]; then
  cat "$server_log"
  echo "robotd did not accept TCP connections on port $port" >&2
  exit 1
fi
# Let robotd process the probe disconnect before the real controller connects.
sleep 0.1
if [[ "${ROBOTKIT_TEST_AUTHENTICATION:-0}" == "1" ]]; then
  python3 "$repo_dir/robotics/robotkit/tests/integration/authentication.py" "$port"
elif [[ "${ROBOTKIT_TEST_MALFORMED_HELLO:-0}" == "1" ]]; then
  python3 "$repo_dir/robotics/robotkit/tests/integration/malformed_hello.py" "$port"
elif [[ "${ROBOTKIT_TEST_PERCEPTION_STALL:-0}" == "1" ]]; then
  python3 "$repo_dir/robotics/robotkit/tests/integration/stalled_observer.py" "$port"
elif [[ "${ROBOTKIT_TEST_BULK:-0}" == "1" ]]; then
  python3 "$repo_dir/robotics/robotkit/tests/integration/stalled_controller.py" "$port"
  if ! grep -Eq 'outbound .*camera=[1-9]' "$server_log"; then
    cat "$server_log"
    echo "robotd did not count camera drops during the stalled controller test" >&2
    exit 1
  fi
else
  # The workspace entry may already be running main.hl while it owns this
  # fixture. Compile the actual client separately instead of replacing it.
  "$repo_dir/haxeon/scripts/haxeon" run --project "$client_project" \
    --output ../build/integration/host/tcp-client.hl -- \
    --port="$port" $client_mode
fi
if [[ "${ROBOTKIT_TEST_AUTHENTICATION:-0}" != "1" && "${ROBOTKIT_TEST_SESSIONS:-0}" != "1" && "${ROBOTKIT_TEST_LOCAL_OWNER:-0}" != "1" \
    && "${ROBOTKIT_TEST_LEASE_TIMEOUT:-0}" != "1" && "${ROBOTKIT_TEST_BULK:-0}" != "1" \
    && "${ROBOTKIT_TEST_SUBSCRIPTIONS:-0}" != "1" \
    && "${ROBOTKIT_TEST_PERCEPTION:-0}" != "1" \
    && "${ROBOTKIT_TEST_PERCEPTION_STALL:-0}" != "1" \
    && "${ROBOTKIT_TEST_MALFORMED_HELLO:-0}" != "1" ]]; then
  wait "$server_pid"
  trap - EXIT
fi
