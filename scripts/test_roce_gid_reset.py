#!/usr/bin/env python3
"""Fixture test for roce_gid.py --reset: a node that is self-consistent at index 4 must come back at 3 after the
rails are re-activated, and plain --repair must leave a self-consistent node alone."""
import os, subprocess, sys, tempfile, textwrap

GID = sys.argv[1] if len(sys.argv) > 1 else "/home/joseyarashio/dgx-spark-tp2-recipes/scripts/roce_gid.py"
DEVS = {"rocep1s0f0": ("enp1s0f0np0", "10.100.184.2"), "roceP2p1s0f0": ("enP2p1s0f0np0", "10.100.185.2")}


def gid(ip):
    a, b, c, d = (int(x) for x in ip.split("."))
    return f"0000:0000:0000:0000:0000:ffff:{a:02x}{b:02x}:{c:02x}{d:02x}"


def build(root, index):
    for dev, (nd, ip) in DEVS.items():
        os.makedirs(f"{root}/class/infiniband/{dev}/device/net/{nd}", exist_ok=True)
        os.makedirs(f"{root}/ipv4", exist_ok=True)
        open(f"{root}/ipv4/{nd}", "w").write(ip)
        p = f"{root}/class/infiniband/{dev}/ports/1"
        os.makedirs(f"{p}/gids", exist_ok=True); os.makedirs(f"{p}/gid_attrs/types", exist_ok=True)
        for f in os.listdir(f"{p}/gids"):
            os.remove(f"{p}/gids/{f}"); os.remove(f"{p}/gid_attrs/types/{f}")
        for i, (g, t) in {0: ("fe80::1", "IB/RoCE v1"), 1: ("fe80::1", "RoCE v2"), 2: (gid(ip), "IB/RoCE v1"),
                          index: (gid(ip), "RoCE v2")}.items():
            open(f"{p}/gids/{i}", "w").write(g); open(f"{p}/gid_attrs/types/{i}", "w").write(t)


def run(root, bindir, *flags):
    env = dict(os.environ, PATH=f"{bindir}:{os.environ['PATH']}")
    r = subprocess.run([sys.executable, GID, ",".join(DEVS), "--sysfs", root, *flags], capture_output=True, text=True, env=env)
    return r.returncode, r.stdout.strip(), r.stderr.strip()


def main():
    with tempfile.TemporaryDirectory() as t:
        root, bindir, calls = f"{t}/sys", f"{t}/bin", f"{t}/calls"
        os.makedirs(bindir)
        open(f"{bindir}/nmcli", "w").write(textwrap.dedent(f"""\
            #!/bin/sh
            printf 'netplan-enp1s0f0np0:enp1s0f0np0\\nnetplan-enP2p1s0f0np0:enP2p1s0f0np0\\n'
            """))
        # fake sudo: record the nmcli call and rebuild the table at the lowest free RoCE v2 index (3)
        open(f"{bindir}/sudo", "w").write(textwrap.dedent(f"""\
            #!/bin/sh
            printf '%s\\n' "$*" >> {calls}
            {sys.executable} -c 'import sys; sys.path.insert(0, "{os.path.dirname(os.path.abspath(__file__))}"); import test_roce_gid_reset as m; m.build("{root}", 3)'
            """))
        for f in ("nmcli", "sudo"):
            os.chmod(f"{bindir}/{f}", 0o755)
        results = []
        build(root, 4)
        rc, out, err = run(root, bindir, "--repair")
        results.append(("repair leaves self-consistent node at 4", rc == 0 and out == "4" and not os.path.exists(calls)))
        rc, out, err = run(root, bindir, "--reset", "--repair")
        n = len(open(calls).read().splitlines()) if os.path.exists(calls) else 0
        results.append(("reset re-activates both rails and returns 3", rc == 0 and out == "3" and n == 2))
        build(root, 3); os.remove(calls)
        rc, out, err = run(root, bindir)
        results.append(("plain lookup at 3, no nmcli", rc == 0 and out == "3" and not os.path.exists(calls)))
        for name, ok in results:
            print(("PASS " if ok else "FAIL ") + name)
        sys.exit(0 if all(ok for _, ok in results) else 1)


if __name__ == "__main__":
    main()
