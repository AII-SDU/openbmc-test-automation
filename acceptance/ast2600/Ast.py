"""SG2042-specific transport. Keep credentials outside the Robot variable store."""
import getpass
import hashlib
import ipaddress
import io
import json
import logging
import os
from pathlib import Path
import re
import secrets
import select
import struct
import subprocess
import sys
import tarfile
import time
from datetime import datetime

import paramiko
import requests
import scp
import urllib3
from robot.api import SkipExecution
from robot.api.deco import keyword, library
from robot.libraries.BuiltIn import BuiltIn
from robot.utils import DotDict

HOST = "192.168.63.229"
USER = "admin_bmc"
PIN = "60550848655f87943634011b659b6448297ebfc86e818d3ed1de2d9a9f0c5b5e"
S = "/Systems/system"
C = "/Chassis/SG2042"
M = "/Managers/bmc"
NET = M + "/EthernetInterfaces/eth0"
EVENT = S + "/LogServices/EventLog"
DUMP = M + "/LogServices/Dump"
FILES = "/var/lib/phosphor-debug-collector/dumps"
SESSIONS = "/SessionService/Sessions"
CAP = ("busctl get-property xyz.openbmc_project.Settings /xyz/openbmc_project/"
       "control/host0/power_cap xyz.openbmc_project.Control.Power.Cap ")
TEMP = "/xyz/openbmc_project/sensors/temperature/AIR_INLET_TEMP1"
BOOT = ["BootSourceOverride" + s for s in ("Enabled", "Target", "Mode")]
_secret = None


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def require(condition, message):
    if not condition:
        raise SkipExecution(message)


def var(name, fallback="OFF"):
    return BuiltIn().get_variable_value("$" + "{" + name + "}", fallback)


def digest(buf):
    return hashlib.sha256(buf).hexdigest()


def fields(data, keys):
    return {k: data[k] for k in keys}


def archive(buf):
    check(0 < len(buf) <= 8388608, "Invalid archive length")
    with tarfile.open(fileobj=io.BytesIO(buf), mode="r:xz") as tar:
        rows = {}
        size = 0
        for member in tar:
            if member.isfile():
                size += member.size
                check(size <= 80000000, "Archive too large")
                check(len(tar.extractfile(member).read()) == member.size, "Truncated file")
                rows[member.name] = member.size
    check(any(n and Path(p).name not in ("summary.log", "dreport.log")
              for p, n in rows.items()), "No diagnostic payload")
    return dict(bytes=len(buf), sha256=digest(buf), files=len(rows))


def header_checks(headers):
    h = {k.lower(): v.strip().lower() for k, v in headers.items()}
    expected = {"x-frame-options": "deny", "pragma": "no-cache",
                "referrer-policy": "no-referrer", "x-content-type-options": "nosniff",
                "x-permitted-cross-domain-policies": "none",
                "cross-origin-embedder-policy": "require-corp",
                "cross-origin-opener-policy": "same-origin",
                "cross-origin-resource-policy": "same-origin"}
    result = {k: h.get(k) == v for k, v in expected.items()}
    age = [s.strip() for s in h.get("strict-transport-security", "").split(";") if s.strip()]
    result["hsts"] = sorted(age) in [sorted(["max-age=31536000", "includesubdomains"] + extra)
                                     for extra in ([], ["preload"])]
    result["cache"] = {"no-store", "max-age=0"} <= {
        s.strip() for s in h.get("cache-control", "").split(",")}
    policy = ("default-src 'none'; img-src 'self' data:; font-src 'self'; style-src 'self'; "
              "script-src 'self'; connect-src 'self' wss:; form-action 'none'; "
              "frame-ancestors 'none'; object-src 'none'; base-uri 'none'")
    def directives(value):
        return sorted((p.split()[0], sorted(p.split()[1:])) for p in value.split(";") if p.strip())
    result["csp"] = directives(h.get("content-security-policy", "")) == directives(policy)
    return result


class Pin(paramiko.MissingHostKeyPolicy):
    def missing_host_key(self, client, host, key):
        check(digest(key.asbytes()) == PIN, "SSH identity changed")


@library(scope="GLOBAL")
class Ast:
    def __init__(self):
        self.loc = None
        self.http = requests.Session()
        self.http.trust_env = False
        self.blocked = False

    @keyword
    def require_switch(self, *names):
        for name in names:
            require(var(name) == "ON", "Requires " + name + ":ON")

    def record(self, name, value):
        data = json.dumps(value, ensure_ascii=False, sort_keys=True)
        check(not (_secret and _secret in data), "Sensitive evidence rejected")
        check(not re.search(r"(?i)authorization:|x-auth-token|bearer |private key", data),
              "Unsafe evidence")
        path = Path(var("OUTPUT DIR")) / "observations.jsonl"
        with path.open("a") as f:
            f.write(json.dumps([time.time(), name, json.loads(data)], ensure_ascii=False) + "\n")

    def client(self):
        c = paramiko.SSHClient()
        c.set_missing_host_key_policy(Pin())
        check(not self.blocked, "Authentication stopped")
        self.blocked = True
        c.connect(HOST, username=USER, password=_secret, allow_agent=False,
                  look_for_keys=False, timeout=8, auth_timeout=10, banner_timeout=10)
        self.blocked = False
        return c

    def ssh(self, cmd):
        with self.client() as c:
            _, out, err = c.exec_command(cmd, timeout=120)
            data = out.read().decode(errors="replace").strip()
            check(out.channel.recv_exit_status() == 0, "SSH command failed")
            return data

    def request(self, path, method="GET", body=None, public=False, headers=None):
        path = path.removeprefix("/redfish/v1")
        check(path.startswith("/") and ".." not in path, "Invalid path")
        session = self.http if not public else requests.Session()
        session.trust_env = False
        try:
            return session.request(method, "https://" + HOST + "/redfish/v1" + path,
                                   headers=headers, json=body, verify=False, timeout=60,
                                   allow_redirects=False)
        finally:
            if public:
                session.close()

    def read(self, path):
        r = self.request(path)
        check(r.status_code == 200, "Redfish GET failed " + str(r.status_code))
        return r.json()

    def write(self, path, body=None, method="PATCH", codes=(200, 204)):
        a = self.request("/AccountService/Oem/DongShan/Security/Actions/Reauthenticate",
                         "POST", {"Password": _secret})
        check(a.ok and a.json().get("Verified"), "OEM reauthentication failed")
        r = self.request(path, method, body)
        check(r.status_code in codes, method + " failed " + str(r.status_code))
        return r

    @keyword
    def login(self):
        global _secret
        require(var("OPENBMC_HOST") == HOST, "Supply explicit approved OPENBMC_HOST")
        check(not self.blocked, "Authentication stopped")
        if self.loc:
            return
        if not _secret:
            require(sys.stdin.isatty(), "No secure terminal. Live run BLOCKED")
            import resource
            resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
            import warnings
            with warnings.catch_warnings():
                warnings.simplefilter("error", getpass.GetPassWarning)
                _secret = getpass.getpass("SG2042 BMC password (hidden) ")
            check(bool(_secret), "Empty credential")
        logging.getLogger("paramiko").disabled = True
        urllib3.disable_warnings(urllib3.exceptions.InsecureRequestWarning)
        check("OpenBMC" in self.ssh("cat /etc/os-release"), "Unexpected OS")
        self.blocked = True
        r = self.request(SESSIONS, "POST", {"UserName": USER, "Password": _secret}, True)
        check(r.status_code == 201, "Session rejected. Stop and check account")
        self.blocked = False
        self.loc = r.headers["Location"]
        self.http.headers["X-Auth-Token"] = r.headers["X-Auth-Token"]
        try:
            check(self.read(M)["UUID"] == "a8207d8f-b2c4-480f-be10-8fd7d4b05210",
                  "Manager mismatch")
        except BaseException:
            self.logout()
            raise

    @keyword
    def logout(self):
        if self.loc:
            try:
                code = self.request(self.loc, "DELETE").status_code
                check(code in (200, 204, 401, 404), "Session cleanup failed")
            finally:
                self.loc = None
                self.http.headers.pop("X-Auth-Token", None)
                self.http.cookies.clear()

    @keyword
    def get(self, path, valid_status_codes=None):
        r = self.request(path)
        check(r.status_code in (200, 404) if valid_status_codes else r.status_code == 200,
              "Resource unavailable")
        return DotDict(dict=r.json())

    @keyword
    def patch(self, path, body, valid_status_codes=None):
        self.require_switch("MAINTENANCE")
        check(path.endswith(S) and set(body) == {"PowerRestorePolicy"}, "Unexpected PATCH")
        self.write(path, body)

    @keyword
    def bmc_execute_command(self, cmd):
        out = self.ssh(cmd)
        if "journalctl" in cmd or "dmesg" in cmd:
            check(bool(out), "No diagnostic output")
            out = dict(lines=len(out.splitlines()), sha256=digest(out.encode()))
            self.record(cmd, out)
            out = json.dumps(out)
        if "systemctl --failed" in cmd:
            out = str(len(out.splitlines()))
        return out, "", 0

    @keyword
    def secure_scp(self, src, dst):
        check(src == "/etc/os-release", "Unexpected file")
        with self.client() as c, scp.SCPClient(c.get_transport()) as transfer:
            transfer.get(src, dst)

    def process(self, cmd):
        return subprocess.Popen(["ipmitool", "-I", "lanplus", "-C", "17", "-H", HOST,
                                 "-U", USER, "-E", "-R", "1"] + cmd.split(),
                                env={"PATH": os.environ["PATH"], "IPMI_PASSWORD": _secret},
                                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT)

    @keyword("Run IPMI Standard Command")
    def ipmi(self, cmd):
        with self.process(cmd) as p:
            try:
                out = p.communicate(timeout=100)[0].decode(errors="replace").strip()
            except subprocess.TimeoutExpired:
                p.kill()
                raise AssertionError("IPMI timed out") from None
            if cmd == "sel elist" and out == "SEL has no entries":
                return ""
            check(p.returncode == 0, "IPMI command failed")
            return out

    def on(self):
        check(self.read(S)["PowerState"] == "On" and
              self.ipmi("chassis power status") == "Chassis Power is on", "Host not On")

    @keyword
    def check_rejections(self):
        key = self.http.headers["X-Auth-Token"]
        self.logout()
        statuses = [self.request(S, public=True, headers=h).status_code for h in
                    ({}, {"X-Auth-Token": secrets.token_hex(24)}, {"X-Auth-Token": key})]
        empty = self.request(SESSIONS, "POST", {"UserName": "", "Password": ""}, True)
        self.record("IF-02 missing, invalid, revoked, empty", statuses + [empty.status_code])
        check(all(s in (401, 403) for s in statuses) and empty.status_code in (400, 401, 403),
              "Unauthorized request not rejected as expected")

    @keyword
    def check_dedicated_rejection(self):
        self.require_switch("NEGATIVE_ONCE")
        name = var("NEGATIVE_USER", "")
        require(bool(re.fullmatch("qa_neg_[a-z0-9]+", name)), "Dedicated QA account required")
        account = self.read("/AccountService/Accounts/" + name)
        require(account["Enabled"] and not account["Locked"] and account["RoleId"] == "ReadOnly"
                and self.read("/AccountService").get("AccountLockoutThreshold") == 0,
                "Non-locking disposable ReadOnly account required")
        (Path(var("OUTPUT DIR")) / "negative.once").touch(exist_ok=False)
        r = self.request(SESSIONS, "POST", {"UserName": name, "Password": secrets.token_hex(32)}, True)
        check(r.status_code in (401, 403) and not self.read("/AccountService/Accounts/" + name)["Locked"],
              "Single rejection or unlocked-state check failed")

    @keyword
    def security_headers(self):
        r = self.request("/")
        results = header_checks(r.headers)
        self.record("IF-03", results)
        check(r.status_code == 200 and all(results.values()), "Security header mismatch")

    @keyword
    def controller_identity(self):
        mc = self.ipmi("mc info")
        raw = bytes.fromhex(self.ipmi("raw 0x06 0x01"))
        services = self.ssh("systemctl show xyz.openbmc_project.LED.GroupManager.service "
                            "multi-user.target -p ActiveState -p NRestarts; busctl get-property "
                            "xyz.openbmc_project.State.BMC /xyz/openbmc_project/state/bmc0 "
                            "xyz.openbmc_project.State.BMC CurrentBMCState")
        self.record("IF-07", [mc, raw.hex(), services])
        for k, v in [("Firmware Revision", "2.13"), ("Manufacturer ID", "49871"),
                     ("Product ID", "257 (0x0101)"), ("Device Available", "yes")]:
            check(re.search("^" + k + r"\s*:\s*" + re.escape(v) + "$", mc, re.M), k)
        check(raw[2:4] == b"\x02\x13" and raw[6:11] == bytes.fromhex("cf c2 00 01 01"),
              "Get Device ID mismatch")
        check(services.count("ActiveState=active") == 2 and "NRestarts=0" in services and
              "BMCState.Ready" in services, "Controller not ready")

    def restore(self, label, action):
        for _ in range(3):
            try:
                action()
                self.record(label, "restored and verified")
                return
            except Exception as exc:
                self.record(label, "restore error " + type(exc).__name__)
                time.sleep(3)
        raise AssertionError(label + " RESTORATION FAILED. Stop further writes")

    @keyword
    def redfish_power_operation(self, operation):
        self.require_switch("MAINTENANCE", "HOST_POWER")
        self.write(S + "/Actions/ComputerSystem.Reset", {"ResetType": operation}, "POST", (200, 202, 204))

    @keyword
    def reboot_controller(self):
        self.require_switch("MAINTENANCE", "BMC_REBOOT")
        cmd = "cat /proc/sys/kernel/random/boot_id"
        old = self.ssh(cmd)
        self.write(M + "/Actions/Manager.Reset", {"ResetType": "GracefulRestart"},
                   "POST", (200, 202, 204))
        self.loc = None
        self.http.headers.pop("X-Auth-Token", None)
        self.http.cookies.clear()
        for _ in range(100):
            time.sleep(5)
            try:
                new = self.ssh(cmd)
                if new != old and self.ssh("systemctl is-active multi-user.target") == "active":
                    break
            except (OSError, paramiko.SSHException, AssertionError):
                continue
        else:
            raise AssertionError("No verified controller recovery")
        self.login()
        self.controller_identity()
        self.record("BMC boot ID", [old, new])

    @keyword
    def boot_round_trip(self, mode="once"):
        self.on()
        original = fields(self.read(S)["Boot"], BOOT)
        require(list(original.values()) == ["Disabled", "None", "UEFI"], "Pending boot override")
        def verify(state):
            desired = {**original, BOOT[0]: state}
            current = fields(self.read(S)["Boot"], BOOT)
            flags = self.ipmi("chassis bootparam get 5")
            self.record("boot", [current, flags])
            check(current == desired and "BIOS EFI boot" in flags and "No override" in flags,
                  "Boot mode or target mismatch")
            check(("Boot Flag Invalid" if state == "Disabled" else "Boot Flag Valid") in flags,
                  "Boot validity mismatch")
            if state != "Disabled":
                check(("only next boot" if state == "Once" else "all future boots") in flags,
                      "Boot persistence mismatch")
        def apply(state):
            self.write(S, {"Boot": {**original, BOOT[0]: state}})
            verify(state)
        verify("Disabled")
        try:
            apply("Once")
            if mode == "persist":
                apply("Continuous")
                self.reboot_controller()
                verify("Continuous")
        finally:
            self.restore("boot", lambda: apply("Disabled"))
            self.on()

    @keyword
    def power_limit_round_trip(self):
        def verify(n, active):
            self.on()
            dcmi = self.ipmi("dcmi power get_limit")
            rf = self.read(C + "/Power")["PowerControl"][0]["PowerLimit"]
            bus = self.ssh(CAP + "PowerCap PowerCapEnable")
            self.record("EN-04", [dcmi, rf, bus])
            check(bus.splitlines() == [f"u {n}", "b " + str(active).lower()], "Power cap D-Bus")
            check(rf == dict(LimitException="NoAction", LimitInWatts=n if active else None),
                  "Power cap Redfish")
            check("No Action" in dcmi and re.search(r"Power Limit:\s*" + str(n) + " Watts", dcmi)
                  and ("Power Limit Active" if active else "No Active Power Limit") in dcmi
                  and re.search(r"Correction time:\s*0 milliseconds", dcmi)
                  and re.search(r"Sampling period:\s*0 seconds", dcmi), "Unsafe DCMI policy")
        def margin():
            data = self.ipmi("dcmi power reading")
            values = [int(i) for i in re.findall(r"(\d+) Watts", data)]
            self.record("EN-04 watts", values)
            check(len(values) == 4 and 0 < min(values) <= max(values) <= 320,
                  "Need 30 W headroom across all readings")
        def set_limit(n):
            check(self.ssh(CAP + "PowerCapEnable") == "b false", "Cap must be inactive")
            packet = struct.pack("<HBBHIHH", 0, 0, 0, n, 0, 0, 0)
            self.ipmi("raw 0x2c 0x04 0xdc " + " ".join(map(str, packet)))
        def reset():
            if self.ssh(CAP + "PowerCapEnable") != "b false":
                self.ipmi("dcmi power deactivate")
            if self.ssh(CAP + "PowerCap") != "u 0":
                set_limit(0)
            verify(0, False)
        verify(0, False)
        margin()
        try:
            set_limit(350)
            verify(350, False)
            margin()
            self.ipmi("dcmi power activate")
            verify(350, True)
            margin()
            self.ipmi("dcmi power deactivate")
            verify(350, False)
        finally:
            self.restore("EN-04", reset)

    @keyword
    def fan_round_trip(self):
        def sample():
            s = self.read(S)
            t = self.read(C + "/Thermal")
            v = {a["Name"]: a["Reading"] for a in t["Fans"] if a["Name"].startswith("Fan")}
            self.record("TH-02", [s["FanSpeed"], v])
            check(s["PowerState"] == "On" and t["Temperatures"] and
                  all(a["Status"]["Health"] == "OK" for a in t["Temperatures"]), "Thermal risk")
            check(len(v) == 8 and sum(k.endswith("pwm") for k in v) == 4 and min(v.values()) > 0,
                  "PWM/RPM incomplete")
            return s["FanSpeed"], v
        mode, base = sample()
        require(mode == "auto" and all(v < 65 for k, v in base.items() if k.endswith("pwm")),
                "Unsafe fan baseline")
        def reset():
            self.write(S, {"FanSpeed": mode})
            time.sleep(8)
            state, v = sample()
            check(state == mode and set(v) == set(base), "Fan restoration")
        try:
            self.write(S, {"FanSpeed": "medium"})
            for _ in range(4):
                time.sleep(3)
                state, v = sample()
                if state == "medium" and all(x == 65 if k.endswith("pwm") else x > 1.1 * base[k]
                                             for k, x in v.items()):
                    return
            raise AssertionError("Medium PWM or RPM response missing")
        finally:
            self.restore("TH-02", reset)

    @keyword
    def network_round_trip(self):
        base = self.read(NET)
        dns = base["NameServers"]
        require(base["DHCPv4"]["DHCPEnabled"] and base["DHCPv4"]["UseDNSServers"]
                and not base["StaticNameServers"] and len(dns) == 1 and
                ipaddress.ip_address(dns[0]).version == 4, "Need one existing DHCP DNS")
        fixed = ["IPv4Addresses", "IPv6Addresses", "DHCPv4", "DHCPv6", "MACAddress", "LinkStatus"]
        def observe(expected):
            n = self.read(NET)
            actual = fields(n, ["HostName", "StaticNameServers"])
            self.record("NW-02", [actual, fields(n, fixed)])
            check(actual == expected and fields(n, fixed) == fields(base, fixed), "Network drift")
            check(self.ssh("hostname") == actual["HostName"], "SSH hostname")
            out = self.ssh("nslookup example.com")
            check(dns[0] in out and re.search(r"Name:\s+example.com\.?\s+Address", out),
                  "DNS resolution missing")
            self.record("example.com", out)
        initial = fields(base, ["HostName", "StaticNameServers"])
        observe(initial)
        for key, value in [("HostName", "ast-" + secrets.token_hex(4)), ("StaticNameServers", dns)]:
            def apply(v):
                self.write(NET, {key: v})
                time.sleep(5)
                observe({**initial, key: v})
            try:
                apply(value)
            finally:
                self.restore("NW-02 " + key, lambda: apply(initial[key]))

    @keyword
    def retry_round_trip(self, mode="temporary"):
        def count():
            n = int(re.search(r"Retry Count\s*:\s*(\d+)", self.ipmi("sol info 1"))[1])
            self.record("SOL-03", n)
            return n
        base = count()
        require(1 <= base <= 7, "Unsupported retry count")
        test = 6 if base == 7 else 7
        def apply(n):
            self.ipmi(f"sol set retry-count {n} 1")
            check(count() == n, "SOL retry count mismatch")
        try:
            apply(test)
            if mode == "persist":
                self.reboot_controller()
                check(count() == test, "SOL persistence")
        finally:
            self.restore("SOL-03", lambda: apply(base))

    @keyword
    def record_console(self, mode):
        reboot = mode == "reboot"
        if reboot:
            self.require_switch("MAINTENANCE", "HOST_POWER", "SOL_BOOT")
            self.on()
        else:
            self.require_switch("SOL_SESSION")
        p = self.process("sol activate")
        buf = b""
        try:
            def capture(seconds, marker):
                nonlocal buf
                end = time.monotonic() + seconds
                while time.monotonic() < end and len(buf) < 4000000:
                    if select.select([p.stdout], [], [], 1)[0]:
                        block = os.read(p.stdout.fileno(), 8192)
                        check(block, "SOL disconnected")
                        buf += block
                        if re.search(marker, buf, re.I | re.S):
                            return
                raise AssertionError("SOL marker timeout")
            capture(15, b"operational")
            if reboot:
                buf = b""
                self.redfish_power_operation("ForceRestart")
                capture(480, rb"(U-Boot|UEFI|EDK II|OpenSBI).*?(Linux version|Starting kernel|login:)")
                self.on()
        finally:
            # Only local ipmitool escape, never send input to the host.
            try:
                if p.poll() is None:
                    p.communicate(b"~.\n", timeout=10)
                check(p.returncode == 0, "SOL session exit failed")
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
                raise AssertionError("SOL teardown timeout") from None
            finally:
                markers = re.findall(rb"U-Boot|UEFI|EDK II|OpenSBI|Linux version|Starting kernel|login:", buf, re.I)
                self.record("SOL capture", [len(buf), digest(buf), [m.decode() for m in markers]])

    def entries(self, service):
        collection = self.read(service + "/Entries")
        members = collection["Members"]
        check(len(members) == collection["Members@odata.count"] and
              "Members@odata.nextLink" not in collection, "Incomplete listing")
        return members

    @keyword
    def event_lifecycle(self):
        self.on()
        require(not self.entries(EVENT) and not self.ipmi("sel elist") and
                not self.ssh("ls -A /var/lib/phosphor-logging/errors") and
                self.read("/EventService/Subscriptions")["Members@odata.count"] == 0,
                "Nonempty logs or event subscribers")
        sdr = self.ipmi("sdr get AIR_INLET_TEMP1")
        header = bytes.fromhex(self.ipmi("raw 0x0a 0x23 0 0 0 0 0 16"))[2:]
        alarms = self.ssh("busctl get-property xyz.openbmc_project.HwmonTempSensor " + TEMP +
                          " xyz.openbmc_project.Sensor.Threshold.Warning WarningAlarmHigh WarningAlarmLow && "
                          "busctl get-property xyz.openbmc_project.HwmonTempSensor " + TEMP +
                          " xyz.openbmc_project.Sensor.Threshold.Critical CriticalAlarmHigh CriticalAlarmLow")
        self.record("LG-02 SDR", [sdr, header.hex(), alarms])
        require("AIR_INLET_TEMP1 (0x1)" in sdr and "Temperature (0x01)" in sdr and
                header[5] == 0x20 and header[7] == header[12] == header[13] == 1 and
                alarms.splitlines() == ["b false"] * 4, "Unsafe sensor baseline")
        marker = b"\xa7" + secrets.token_bytes(2)
        packet = bytes.fromhex("00 00 02 00 00 00 00 20 00 04 01 01 81") + marker
        (Path(var("OUTPUT DIR")) / "event.once").touch(exist_ok=False)
        start = time.time()
        answer = bytes.fromhex(self.ipmi("raw 0x0a 0x44 " + " ".join(map(str, packet))))
        rid = int.from_bytes(answer, "little")
        check(len(answer) == 2 and 0 < rid < 65535, "Uncertain Add SEL result. Inspect manually")
        path = EVENT + "/Entries/" + str(rid)
        self.record("LG-02 created", [rid, marker.hex()])
        time.sleep(2)
        entry = self.read(path)
        dbcmd = (f"busctl get-property xyz.openbmc_project.Logging /xyz/openbmc_project/logging/entry/{rid}"
                 " xyz.openbmc_project.Logging.Entry AdditionalData Timestamp Resolved")
        data = self.ssh(dbcmd)
        stamp = datetime.fromisoformat(entry["Created"]).timestamp()
        check(entry["Id"] == str(rid) and abs(stamp - start) < 30 and
              "SENSOR_DATA=" + marker.hex().upper() in data and "GENERATOR_ID=32" in data and
              "RECORD_TYPE=2" in data and f"t {round(stamp * 1000)}" in data,
              "Cannot prove ownership. No deletion")
        try:
            sel = self.ipmi("sel elist")
            record = bytes.fromhex(self.ipmi(f"raw 0x0a 0x43 0 0 {rid%256} {rid//256} 0 255"))[2:]
            self.record("LG-02 readback", [entry["Created"], data, sel, record.hex(" ")])
            check(entry["Resolved"] is False, "Unexpected initial resolution")
            self.write(path, {"Resolved": True})
            check(self.read(path)["Resolved"] is True and "b true" in self.ssh(dbcmd),
                  "Resolution mismatch")
            check(record[:2] == answer and record[2] == 2 and
                  int.from_bytes(record[3:7], "little") == int(stamp) and record[7:] == packet[7:]
                  and "AIR_INLET_TEMP1" in sel and "SENSOR_PATH=" + TEMP + '"' in data,
                  "Standard SEL mapping mismatch")
        finally:
            check(self.read(path)["Created"] == entry["Created"] and
                  "SENSOR_DATA=" + marker.hex().upper() in self.ssh(dbcmd), "Ownership changed")
            self.write(path, method="DELETE")
            time.sleep(2)
            codes = [self.request(path).status_code,
                     self.request(path + "/attachment", headers={"Accept": "application/json"}).status_code,
                     self.request(path + "/attachment", headers={"Accept": "application/octet-stream"}).status_code]
            self.record("LG-02 entry JSON attachment binary attachment", codes)
            check(not self.entries(EVENT) and not self.ipmi("sel elist") and
                  not self.ssh("ls -A /var/lib/phosphor-logging/errors") and codes[:2] == [404, 404],
                  "Event cleanup incomplete")
            self.on()

    def dump_files(self):
        text = self.ssh("cd " + FILES + " && find . -type f -exec sha256sum {} \\;")
        return {v.split(None, 1)[1]: v.split()[0] for v in text.splitlines()}

    @keyword
    def diagnostic_archives(self):
        tmp = self.ssh("umask 077; mktemp -d /tmp/ast.XXXXXXXX")
        check(re.fullmatch(r"/tmp/ast\.[a-zA-Z0-9]{8}", tmp), "Temporary path")
        target = tmp + "/ast.tar.xz"
        try:
            self.ssh(f"umask 077; dreport -d {tmp} -n ast -t user -s 4096 >/dev/null 2>&1")
            with self.client() as c, c.open_sftp() as sf, sf.open(target, "rb") as f:
                buf = f.read(8388609)
            check(self.ssh("sha256sum " + target).split()[0] == digest(buf), "dreport digest")
            self.record("dreport", archive(buf))
        finally:
            self.ssh(f"rm -f {target} && rmdir {tmp} && test ! -e {tmp}")
        original = self.dump_files()
        ids = {m["@odata.id"] for m in self.entries(DUMP)}
        space = int(self.ssh("df -k " + FILES).splitlines()[-1].split()[3])
        used = int(self.ssh("du -sk " + FILES).split()[0])
        service = self.read(DUMP)
        require(len(ids) < min(20, service.get("MaxNumberOfRecords") or 20) - 1
                and used + 512 < 1024 and space > 4096 and
                'BUILD_ID="20261221151321"' in self.ssh("cat /etc/os-release"),
                "Unknown build/quota or insufficient space")
        self.record("Dump baseline", [sorted(ids), original, used, space])
        (Path(var("OUTPUT DIR")) / "dump.once").touch(exist_ok=False)
        r = self.write(DUMP + "/Actions/LogService.CollectDiagnosticData",
                       {"DiagnosticDataType": "Manager"}, "POST", (202,))
        task = r.json()["@odata.id"]
        check(re.fullmatch("/redfish/v1/TaskService/Tasks/[0-9]+", task), "Unknown task")
        for _ in range(90):
            t = self.read(task)
            if t["TaskState"] in ("Completed", "Exception", "Cancelled"):
                break
            time.sleep(2)
        check(t["TaskState"] == "Completed", "Dump task incomplete. Inspect pending object")
        paths = [line.split(":", 1)[1].strip() for line in t["Payload"]["HttpHeaders"]
                 if line.lower().startswith("location:")]
        check(len(paths) == 1, "Missing task ownership")
        path = paths[0]
        check(re.fullmatch("/redfish/v1" + DUMP + "/Entries/[0-9]+", path) and path not in ids
              and not any(p.startswith("./" + path.split("/")[-1] + "/") for p in original),
              "Not a new dump")
        obj = self.read(path)
        check(obj["@odata.id"] == path, "Unexpected Dump ID")
        try:
            uri = path + "/attachment"
            check(obj["AdditionalDataURI"] == uri, "Attachment URI")
            response = self.request(uri)
            buf = response.content
            check(response.status_code == 200 and len(buf) == obj["AdditionalDataSizeBytes"] and
                  [h for p,h in self.dump_files().items() if p.startswith("./" + obj["Id"] + "/")]
                  == [digest(buf)], "Dump length or digest")
            self.record("Manager Dump", [task, path, archive(buf)])
        finally:
            check(self.read(path)["Created"] == obj["Created"], "Dump ownership changed")
            deleted = self.write(path, method="DELETE")
            time.sleep(2)
            codes = [deleted.status_code, self.request(path).status_code,
                     self.request(path + "/attachment").status_code]
            self.record("Dump cleanup", codes)
            check(codes == [200, 404, 404] and self.dump_files() == original and
                  {m["@odata.id"] for m in self.entries(DUMP)} == ids, "Dump cleanup drift")

    @keyword
    def failure_probe(self):
        # A nested TestSuite.run closes the active parent XML writer. Run only
        # the controlled failure in a clean interpreter, without credentials.
        script = """
from robot.api import TestSuite
child = TestSuite("Isolated FFDC")
child.tests.create("Synthetic failure").body.create_keyword(
    name="Fail", args=["expected diagnostic trigger"])
result = child.run(output=None, log=None, report=None, console="none")
test = result.suite.tests[0]
if test.status == "FAIL" and test.message == "expected diagnostic trigger":
    raise SystemExit(42)
raise SystemExit(1)
"""
        child = subprocess.run([sys.executable, "-I", "-B", "-c", script],
                               capture_output=True, timeout=30, env={"PATH": os.environ["PATH"]})
        check(child.returncode == 42, "Missing expected child failure")
        evidence = {}
        for command in ("uname -a", "journalctl -n 20 --no-pager"):
            text = self.ssh(command)
            check(bool(text), "Empty failure diagnostics")
            evidence[command] = [len(text), digest(text.encode())]
        self.record("FFDC-04 expected child failure", evidence)

    def log_snapshot(self):
        import base64
        rows = self.entries(EVENT)
        require(rows, "No events to back up")
        sel = self.ipmi("sel elist")
        entries = {}
        for row in rows:
            rid = row["Id"]
            check(rid.isdigit() and rid not in entries, "Invalid or duplicate log ID")
            path = EVENT + "/Entries/" + rid
            entry = self.read(path)
            check(entry["Id"] == rid and entry["AdditionalDataURI"] ==
                  "/redfish/v1" + path + "/attachment", "Attachment not addressable")
            resp = self.request(path + "/attachment", headers={"Accept": "application/json"})
            check(resp.status_code == 200, "Log export failed")
            raw = base64.b64decode(resp.content, validate=True)
            check(raw and digest(raw) == self.ssh(
                "sha256sum /var/lib/phosphor-logging/errors/" + rid).split()[0],
                "Device attachment hash mismatch")
            entries[rid] = [entry, resp.content.decode("ascii")]
        check(set(self.ssh("ls /var/lib/phosphor-logging/errors").split()) == set(entries)
              and self.entries(EVENT) == rows and self.ipmi("sel elist") == sel, "Unstable log set")
        return json.dumps([entries, sel], sort_keys=True).encode()

    def backup_logs(self):
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
        import stat
        directory = Path(var("PRIVATE_BACKUP_DIR", ""))
        require(directory.is_absolute() and directory.is_dir() and not directory.is_symlink()
                and directory.stat().st_uid == os.getuid() and stat.S_IMODE(directory.stat().st_mode) == 0o700
                and not directory.resolve().is_relative_to(Path(var("OUTPUT DIR")).resolve()),
                "Separate private backup directory required")
        data = self.log_snapshot()
        keyfile = directory / (secrets.token_hex(12) + ".key")
        dest = Path(var("OUTPUT DIR")) / (keyfile.stem + ".aesgcm")
        with os.fdopen(os.open(keyfile, os.O_WRONLY | os.O_EXCL | os.O_CREAT, 0o600), "wb") as f:
            f.write(AESGCM.generate_key(bit_length=256))
            f.flush()
            os.fsync(f.fileno())
        nonce = os.urandom(12)
        with dest.open("xb") as f:
            f.write(nonce + AESGCM(keyfile.read_bytes()).encrypt(nonce, data, HOST.encode()))
            f.flush()
            os.fsync(f.fileno())
        saved = dest.read_bytes()
        check(AESGCM(keyfile.read_bytes()).decrypt(saved[:12], saved[12:], HOST.encode()) == data,
              "Backup verification failed")
        self.record("LG-03 verified", [dest.name, digest(saved), digest(data)])
        return data

    @keyword
    def log_persistence(self):
        self.require_switch("MAINTENANCE", "BMC_REBOOT", "LOG_BACKUP")
        service = self.read(EVENT)
        policy = service["OverWritePolicy"]
        self.record("LG-03 rotation policy", [policy, service.get("MaxNumberOfRecords"),
                                              self.ipmi("sel info")])
        check(policy == "WrapsWhenFull", "Rotation policy mismatch")
        before = self.backup_logs()
        self.reboot_controller()
        check(self.log_snapshot() == before, "Log persistence mismatch")
        self.record("LG-03", "persistence verified")
        self.require_switch("ROTATION_FIXTURE")
        self.verify_fixture("LG-03")

    @keyword
    def clear_verified_logs(self):
        self.require_switch("MAINTENANCE", "LOG_CLEAR")
        expected = var("APPROVED_LOG_SHA256", "")
        require(re.fullmatch("[a-f0-9]{64}", expected), "Explicit verified snapshot digest required")
        saved = self.backup_logs()
        check(digest(saved) == expected and self.log_snapshot() == saved,
              "Refuse changed or unapproved log set")
        self.write(EVENT + "/Actions/LogService.ClearLog", {}, "POST")
        time.sleep(3)
        check(not self.entries(EVENT) and not self.ipmi("sel elist") and
              not self.ssh("ls -A /var/lib/phosphor-logging/errors"), "Clear verification failed")
        self.record("LG-03 cleared", expected)

    @keyword
    def verify_fixture(self, case):
        gates = {"TH-03": "FAULT_FIXTURE", "NW-03": "NETWORK_FIXTURE", "BT-02": "SD_BOOT",
                 "BT-03": "PXE_BOOT", "PW-04": "AC_WINDOW", "LG-03": "ROTATION_FIXTURE"}
        self.require_switch("MAINTENANCE", gates[case])
        path = Path(var("FIXTURE_DIR", "")) / (case + ".json")
        require(path.is_absolute() and path.is_file(), "Provide external fixture evidence")
        x = json.loads(path.read_text())
        check(x["target"] == HOST and x["case"] == case and
              0 <= time.time() - x["epoch"] <= 86400, "Wrong or stale fixture")
        if case == "TH-03":
            fans = {v["Name"]: v for v in self.read(C + "/Thermal")["Fans"]}
            fan = fans[x["fan"]]
            check(x["before"] > 0 and x["fault"] == 0 and fan["Reading"] > 0 and
                  fan["Status"]["Health"] == "OK" and any(
                      a["Id"] == x["event"] and x["fan"] in a["Message"] and a["Resolved"]
                      for a in self.entries(EVENT)), "Fault or recovery evidence missing")
        elif case == "NW-03":
            keys = ["MACAddress", "DHCPv4", "IPv4Addresses", "IPv6Addresses", "VLAN"]
            live = fields(self.read(NET), keys)
            check(x["secondary_reachable"] is True and live == x["before"] and
                  x["changed"]["MACAddress"] == live["MACAddress"] and
                  all(x["changed"][k] != live[k] for k in keys[1:]), "Network recovery missing")
        elif case.startswith("BT"):
            self.on()
            markers = (r"(?:mmc|SD card)" if case == "BT-02" else r"(?:PXE|TFTP)")
            check(x["target_override"] in (["SDCard", "Hdd", "Usb", "UefiTarget"]
                  if case == "BT-02" else ["Pxe"]) and
                  re.search(markers + r".*(?:Linux version|login:)", x["console"], re.S | re.I)
                  and x["boot_id_before"] != x["boot_id_after"] and
                  fields(self.read(S)["Boot"], BOOT) == x["original_boot"],
                  "Boot medium or recovery unverified")
        elif case == "PW-04":
            system = self.read(S)
            expected = {"AlwaysOn": "On", "AlwaysOff": "Off", "LastState": x["pre_ac_power"]}[x["policy"]]
            check(x["ac_removed"] is True and x["offline"] is True and
                  x["original_policy"] == system["PowerRestorePolicy"] and
                  self.ssh("cat /proc/sys/kernel/random/boot_id") == x["after"] != x["before"]
                  and system["PowerState"] == expected and
                  self.ipmi("chassis power status").lower().endswith("is " + expected.lower()),
                  "AC or policy restoration unverified")
        else:
            old = x["oldest_first"]
            current = {a["Id"] for a in self.entries(EVENT)}
            check(len(old) == len(set(old)) == x["capacity"] > 0 and x["new"] not in old and
                  current == set(old[1:] + [x["new"]]), "Rotation not demonstrated")
        self.record(case + " external observation", digest(path.read_bytes()))
