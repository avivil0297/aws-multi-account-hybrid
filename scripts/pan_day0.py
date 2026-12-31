#!/usr/bin/env python3
"""
Day-0 for the Israel-site VM-Series (replaces lab pages 9-10: first SSH login + password).

A fresh VM-Series on AWS only accepts SSH with the EC2 key pair; there is no admin
password and therefore no API key. This script:
  1. waits for the management plane (first boot takes ~10-15 min)
  2. sets the admin password from Secrets Manager (non-interactive, via phash)
  3. generates an XML API key and stores it in Secrets Manager
  4. BYOL: if the firewall has no license yet, fetches it with the shared auth code
     from Secrets Manager (never printed), then waits for the post-license restart
Idempotent: if the stored password already works, it only refreshes the API key,
and if a license is already installed it does not touch licensing (no extra activation).

Usage (Makefile `day0` target does this):
  pip install -r scripts/requirements.txt
  AWS_PROFILE=lovely-net python3 scripts/pan_day0.py --host <mgmt_ip> --key ~/.ssh/lovely-pan
"""
import argparse
import getpass
import re
import socket
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path

import boto3
import paramiko
import requests
import urllib3
from netmiko import ConnectHandler

urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)  # factory self-signed cert

REGION = "eu-central-1"
PW_SECRET = "lovely/israel-pan/admin-password"
KEY_SECRET = "lovely/israel-pan/api-key"
AUTH_SECRET = "lovely/israel-pan/auth-code"


def log(msg):
    print(f"[day0] {msg}", flush=True)


def wait_for_port(host, port, timeout_s):
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        try:
            with socket.create_connection((host, port), timeout=5):
                return True
        except OSError:
            time.sleep(15)
    return False


def wait_for_api(api, timeout_s):
    """True once the PAN web server answers on api (host:port). Works through the EICE tunnel,
    where the local port is open long before the firewall itself is ready."""
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        try:
            requests.get(f"https://{api}/php/login.php", verify=False, timeout=10)
            return True
        except requests.RequestException:
            time.sleep(15)
    return False


def keygen(host, password):
    """Return an API key, or None if the password is not (yet) valid."""
    try:
        r = requests.post(f"https://{host}/api/", data={"type": "keygen", "user": "admin", "password": password},
                          verify=False, timeout=30)
    except requests.RequestException:
        return None
    root = ET.fromstring(r.text)
    if root.get("status") != "success":
        return None
    return root.findtext("./result/key")


def key_passphrase(key_file):
    """None for an unencrypted key; otherwise ask once (never stored, never printed)."""
    try:
        paramiko.RSAKey.from_private_key_file(key_file)
        return None
    except paramiko.PasswordRequiredException:
        return getpass.getpass(f"[day0] passphrase for {key_file}: ")


def set_password_via_ssh(host, key_file, password, port=22):
    dev = {"device_type": "paloalto_panos", "host": host, "port": port, "username": "admin",
           "use_keys": True, "key_file": key_file, "passphrase": key_passphrase(key_file),
           "conn_timeout": 30, "read_timeout_override": 120}
    for attempt in range(1, 21):  # SSH answers before the mgmt plane is ready
        try:
            conn = ConnectHandler(**dev)
            break
        except Exception as exc:  # noqa: BLE001
            log(f"SSH not ready ({attempt}/20): {exc.__class__.__name__}; retry in 30s")
            time.sleep(30)
    else:
        sys.exit(f"Failed to SSH to admin@{host} with {key_file} - check admin_cidrs and the key pair")

    with conn:
        out = conn.send_command(f"request password-hash password {password}")
        m = re.search(r"(\$\d\$\S+)", out)
        if not m:
            sys.exit("Could not parse password hash from PAN-OS output")
        conn.send_config_set([f"set mgt-config users admin phash {m.group(1)}"])
        log("committing admin password ...")
        conn.commit()


def op(host, api_key, cmd):
    """Run an operational command over the XML API. Returns the parsed <response>, or None if unreachable."""
    try:
        r = requests.post(f"https://{host}/api/", data={"type": "op", "cmd": cmd, "key": api_key},
                          verify=False, timeout=120)
        return ET.fromstring(r.text)
    except (requests.RequestException, ET.ParseError):
        return None


def installed_licenses(host, api_key):
    """List of installed license features, or None if the API is not answering (e.g. restarting)."""
    root = op(host, api_key, "<request><license><info></info></license></request>")
    if root is None or root.get("status") != "success":
        return None
    return [e.findtext("feature") for e in root.findall(".//licenses/entry")]


SERIALS_FILE = Path(__file__).resolve().parent.parent / "docs" / "pan-serials.md"


def record_serial(host, api_key):
    """Append this firewall's serial to docs/pan-serials.md (once). The license owner needs the list to
    delicense destroyed firewalls in the CSP (Software NGFW Devices > Deactivate Firewall)."""
    root = op(host, api_key, "<show><system><info></info></system></show>")
    serial = None if root is None else root.findtext(".//system/serial")
    if not serial or serial == "unknown":
        log("could not read the serial - add it to docs/pan-serials.md by hand (show system info)")
        return
    if SERIALS_FILE.exists() and serial in SERIALS_FILE.read_text():
        log(f"serial {serial} already in {SERIALS_FILE.name}")
        return
    if not SERIALS_FILE.exists():
        SERIALS_FILE.parent.mkdir(parents=True, exist_ok=True)
        SERIALS_FILE.write_text("# VM-Series serials (send to the license owner to delicense destroyed firewalls)\n\n"
                                "| Activated | Destroyed | Serial | Notes |\n|---|---|---|---|\n")
    with SERIALS_FILE.open("a") as f:
        f.write(f"| {time.strftime('%Y-%m-%d')} | | `{serial}` | mgmt {host} |\n")
    log(f"serial {serial} recorded in docs/{SERIALS_FILE.name}")


def ensure_license(host, api_key, sm, timeout_s):
    # "API not answering" (None) must never be mistaken for "no license" ([]):
    # that would fetch again and burn another activation of the shared code.
    for _ in range(10):
        licenses = installed_licenses(host, api_key)
        if licenses is not None:
            break
        time.sleep(30)
    else:
        sys.exit("Could not read the license state from the firewall - not fetching (to protect the shared auth code)")
    if licenses:
        log(f"license already installed ({', '.join(filter(None, licenses))}) - skipping, no activation used")
        record_serial(host, api_key)
        return

    try:
        auth_code = sm.get_secret_value(SecretId=AUTH_SECRET)["SecretString"].strip()
    except sm.exceptions.ResourceNotFoundException:
        sys.exit(f"No value in {AUTH_SECRET}. Put the shared auth code there first (see README), then re-run day0.")

    log("no license yet - fetching it with the auth code from Secrets Manager (consumes ONE activation) ...")
    root = op(host, api_key, f"<request><license><fetch><auth-code>{auth_code}</auth-code></fetch></license></request>")
    # PAN-OS may echo the code in its messages: scrub before printing anything.
    msg = "" if root is None else " ".join(t.strip() for t in root.itertext() if t.strip()).replace(auth_code, "***")
    if root is None:
        # Seen on 2026-11-22: the fetch SUCCEEDED but the HTTP answer never arrived (the management
        # plane restarts services right after installing the license). Never fetch again here:
        # just wait and read the license state.
        log("no HTTP answer to the fetch (normal: services restart after install) - checking license state ...")
    elif root.get("status") != "success":
        sys.exit(f"License fetch failed: {msg}. Check mgmt internet egress/DNS and the auth code.")
    else:
        log(f"PAN-OS: {msg}")

    log("waiting for the post-license restart (usually 5-10 min) ...")
    time.sleep(60)
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        licenses = installed_licenses(host, api_key)
        if licenses:
            log(f"licensed: {', '.join(filter(None, licenses))}")
            record_serial(host, api_key)
            return
        time.sleep(30)
    sys.exit("License fetch reported success but no license is visible yet - check Device > Licenses on the firewall")


def wait_for_payg_license(host, api_key, timeout_s):
    """PAYG: the firewall licenses itself through AWS Marketplace metering. Never fetch, only wait and report."""
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        licenses = installed_licenses(host, api_key)
        if licenses:
            log(f"PAYG licensed by Marketplace: {', '.join(filter(None, licenses))}")
            return
        log("PAYG: waiting for the Marketplace license to appear ...")
        time.sleep(30)
    sys.exit("PAYG license did not appear - check mgmt internet egress and the Marketplace subscription")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", required=True, help="PAN management address (127.0.0.1 with the EICE tunnel)")
    ap.add_argument("--https-port", type=int, default=443, help="8443 through the EICE tunnel (make tunnel)")
    ap.add_argument("--ssh-port", type=int, default=22, help="2222 through the EICE tunnel (make tunnel)")
    ap.add_argument("--key", required=True, help="private key matching the EC2 key pair")
    ap.add_argument("--boot-timeout", type=int, default=1500)
    ap.add_argument("--no-license", action="store_true", help="skip the BYOL licensing step")
    ap.add_argument("--license-mode", choices=["byol", "payg"], default="byol",
                    help="payg: Marketplace licenses itself, never fetch; byol: fetch with the shared auth code")
    args = ap.parse_args()

    sm = boto3.client("secretsmanager", region_name=REGION)
    password = sm.get_secret_value(SecretId=PW_SECRET)["SecretString"]

    log(f"waiting for the PAN web server on {args.host}:{args.https_port} ...")
    api = f"{args.host}:{args.https_port}"
    if not wait_for_api(api, args.boot_timeout):
        sys.exit(f"PAN web server on {api} unreachable after {args.boot_timeout}s - check the tunnel (make tunnel) / instance state")

    # After a start, the login page answers minutes before the auth backend does. Give keygen
    # a few minutes before concluding there is no password (that path needs SSH + the key passphrase).
    api_key = None
    for attempt in range(1, 13):
        api_key = keygen(api, password)
        if api_key:
            break
        log(f"API not ready or password not set yet ({attempt}/12), retry in 20s")
        time.sleep(20)
    if api_key:
        log("admin password already set - refreshing API key only")
    else:
        set_password_via_ssh(args.host, args.key, password, args.ssh_port)
        for _ in range(20):
            api_key = keygen(api, password)
            if api_key:
                break
            time.sleep(15)
        if not api_key:
            sys.exit("Password set but keygen still fails - check System logs on the firewall")

    sm.put_secret_value(SecretId=KEY_SECRET, SecretString=api_key)
    log(f"API key stored in Secrets Manager: {KEY_SECRET}")

    if args.no_license:
        log("--no-license: skipping BYOL licensing")
    elif args.license_mode == "payg":
        wait_for_payg_license(api, api_key, args.boot_timeout)
    else:
        ensure_license(api, api_key, sm, args.boot_timeout)


if __name__ == "__main__":
    main()
