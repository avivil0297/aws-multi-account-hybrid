#!/usr/bin/env bash
# Open / close tunnels to the PAN management interface, with no inbound rule from the internet.
#   localhost:$SSH_PORT   -> EICE -> PAN 22                                  (day0 SSH)
#   localhost:$HTTPS_PORT -> EICE -> jump VM:22 -> SSH -L -> PAN 443         (GUI, XML API)
# EICE only allows remote ports 22 and 3389, hence the SSH port-forward for 443.
# Access = IAM identity (SSO + MFA), logged in CloudTrail. Works from any network.
# Env (set by the Makefile): PAN_INSTANCE_ID, PAN_MGMT_IP, JUMP_INSTANCE_ID, HTTPS_PORT, SSH_PORT, AWS_PROFILE.
set -euo pipefail
cmd=${1:-open}
REGION=eu-central-1
dir="${XDG_RUNTIME_DIR:-/tmp}/lovely-pan-tunnel"
mkdir -p "$dir"
chmod 700 "$dir"

listening() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

close_all() {
  for f in "$dir"/*.pid; do
    [ -e "$f" ] || continue
    kill "$(cat "$f")" 2>/dev/null || true
    rm -f -- "$f"
  done
  rm -f -- "$dir/instances"
}

wait_port() {
  for _ in $(seq 1 40); do listening "$1" && return 0; sleep 1; done
  echo "tunnel on localhost:$1 did not start, see $dir/$1.log" >&2
  return 1
}

case "$cmd" in
  open)
    : "${PAN_INSTANCE_ID:?run via make tunnel}" "${JUMP_INSTANCE_ID:?no jump VM (enable_test_instance=false?)}"
    : "${PAN_MGMT_IP:?run via make tunnel}"
    ssh_port=${SSH_PORT:-2222}; https_port=${HTTPS_PORT:-8443}
    # A rebuild gives new instance IDs: drop tunnels that point at the old ones.
    ids="$PAN_INSTANCE_ID $JUMP_INSTANCE_ID"
    if [ -e "$dir/instances" ] && [ "$(cat "$dir/instances")" != "$ids" ]; then close_all; fi
    echo "$ids" > "$dir/instances"

    # 1) SSH straight to the firewall (EICE allows port 22)
    if listening "$ssh_port"; then
      echo "tunnel localhost:$ssh_port -> PAN:22 already open"
    else
      nohup aws ec2-instance-connect open-tunnel --region "$REGION" \
        --instance-id "$PAN_INSTANCE_ID" --remote-port 22 --local-port "$ssh_port" \
        > "$dir/$ssh_port.log" 2>&1 &
      echo $! > "$dir/$ssh_port.pid"
      wait_port "$ssh_port"
      echo "tunnel localhost:$ssh_port -> PAN:22 open"
    fi

    # 2) HTTPS: SSH port-forward through the jump VM (EICE does not allow 443)
    if listening "$https_port"; then
      echo "tunnel localhost:$https_port -> PAN:443 already open"
    else
      key="$dir/jump_ed25519"
      [ -f "$key" ] || ssh-keygen -q -t ed25519 -N "" -C lovely-jump -f "$key"
      # Instance Connect pushes the public key for 60 s: enough to authenticate once.
      aws ec2-instance-connect send-ssh-public-key --region "$REGION" \
        --instance-id "$JUMP_INSTANCE_ID" --instance-os-user ec2-user \
        --ssh-public-key "file://$key.pub" > /dev/null
      SSH_ASKPASS_REQUIRE=never nohup ssh -N -i "$key" \
        -L "127.0.0.1:$https_port:$PAN_MGMT_IP:443" \
        -o ExitOnForwardFailure=yes -o ServerAliveInterval=30 -o BatchMode=yes \
        -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$HOME/.ssh/known_hosts_lovely" \
        -o ProxyCommand="aws ec2-instance-connect open-tunnel --region $REGION --instance-id $JUMP_INSTANCE_ID" \
        "ec2-user@$JUMP_INSTANCE_ID" > "$dir/$https_port.log" 2>&1 &
      echo $! > "$dir/$https_port.pid"
      wait_port "$https_port"
      echo "tunnel localhost:$https_port -> PAN:443 open (via the jump VM)"
    fi
    ;;
  close)
    close_all
    echo "PAN tunnels closed"
    ;;
  *)
    echo "usage: $0 open|close" >&2; exit 2
    ;;
esac
