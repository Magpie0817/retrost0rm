"""Remote linker helper for the Windows port.

Apple's ld64 (built from cctools-port on our Linux build server) is the only
linker we have that can produce 32-bit ARM Mach-O (armv6/armv7/armv7s) for
iOS 6.  lld (which runs natively here) only handles 64-bit Mach-O.

`xcrun ld -arch armv7s ...` calls link(): the input files are uploaded to the
server through SFTP, ld64 runs there and the `-o` products are downloaded
back.  Connection details live in tools/winbin/ld64_remote.json:

    {"host": "...", "port": 22, "user": "root", "password": "...",
     "ld64": "/root/ld64build/out/bin/ld64",
     "libdir": "/root/ld64build/tapi/lib",
     "workdir": "/root/ldwork"}
"""

import json
import os
import shlex
import sys
import time


def _winbin():
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "winbin")


def _cfg():
    path = os.environ.get("RETROST0RM_LD64_REMOTE") or os.path.join(_winbin(), "ld64_remote.json")
    if not os.path.isfile(path):
        return None
    try:
        with open(path, "r", encoding="utf-8") as fh:
            cfg = json.load(fh)
        return cfg if cfg.get("host") and cfg.get("ld64") else None
    except (OSError, ValueError):
        return None


def configured():
    return _cfg() is not None


def _map_args(args):
    mapped = []
    inputs = []
    outputs = []
    i = 0
    n = 0
    while i < len(args):
        a = args[i]
        if a == "-o" and i + 1 < len(args):
            local = args[i + 1]
            name = "out%d" % len(outputs)
            outputs.append((name, local))
            mapped += ["-o", name]
            i += 2
            continue
        if a.startswith("-") and len(a) > 1:
            mapped.append(a)
            i += 1
            continue
        if os.path.isfile(a):
            name = "in%d_%s" % (n, os.path.basename(a).replace(" ", "_"))
            n += 1
            inputs.append((a, name))
            mapped.append(name)
        else:
            mapped.append(a)
        i += 1
    return mapped, inputs, outputs


def link(args):
    cfg = _cfg()
    if cfg is None:
        print("ld64_remote: not configured", file=sys.stderr)
        return 1
    try:
        import paramiko
    except ImportError:
        print("ld64_remote: paramiko is missing (pip install paramiko)", file=sys.stderr)
        return 1

    mapped, inputs, outputs = _map_args(list(args))
    client = paramiko.SSHClient()
    client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    client.connect(cfg["host"], port=int(cfg.get("port", 22)), username=cfg.get("user", "root"),
                   password=cfg.get("password"), timeout=30, banner_timeout=30, auth_timeout=30)
    sftp = client.open_sftp()
    base = cfg.get("workdir", "/root/ldwork").rstrip("/")
    job = base + "/j%d" % int(time.time() * 1000)
    try:
        try:
            sftp.mkdir(base)
        except OSError:
            pass
        sftp.mkdir(job)
        for local, name in inputs:
            sftp.put(local, job + "/" + name)
        cmd = "cd %s && %s %s %s" % (
            shlex.quote(job), "LD_LIBRARY_PATH=" + shlex.quote(cfg["libdir"]) + " " if cfg.get("libdir") else "",
            shlex.quote(cfg["ld64"]), " ".join(shlex.quote(x) for x in mapped))
        _stdin, stdout, stderr = client.exec_command(cmd, timeout=300)
        out = stdout.read().decode("utf-8", "replace")
        err = stderr.read().decode("utf-8", "replace")
        rc = stdout.channel.recv_exit_status()
        if out.strip():
            sys.stdout.write(out)
        if err.strip():
            sys.stderr.write(err)
        if rc != 0:
            return rc
        for name, local in outputs:
            parent = os.path.dirname(os.path.abspath(local))
            if parent and not os.path.isdir(parent):
                os.makedirs(parent, exist_ok=True)
            sftp.get(job + "/" + name, local)
        return 0
    finally:
        try:
            _stdin, so, _se = client.exec_command("rm -rf " + shlex.quote(job), timeout=30)
            so.channel.recv_exit_status()
        except Exception:
            pass
        try:
            sftp.close()
        except Exception:
            pass
        client.close()
