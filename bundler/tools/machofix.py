#!/usr/bin/env python3
"""machofix.py fix|check BUNDLE: make every Mach-O of the bundle load only from the bundle or the system.

fix:   each dependency / install id that names a path outside the system (/opt/homebrew, /usr/local, a build machine's home ...)
       becomes @rpath/<leaf>; the leaf must be a file of the bundle (searched in the dirs below, aliases for versioned names);
       an rpath relative to the file (@loader_path/...) to that dir is added; absolute rpaths are dropped. The caller re-signs.
check: exit 1 when any Mach-O still names a non-system absolute path (load command, id or rpath), or an @rpath leaf that no
       rpath of the file (nor the bundle's library dirs) holds. Prints one line per problem.
Standard library + Apple's otool/install_name_tool only."""
import os, subprocess, sys

SYSTEM = ("/usr/lib/", "/System/")
# where bundle libraries live, searched in order (relative to the bundle root)
LIBDIRS = ("anyps5/build-arm64/core/libs/libs/unpatched", "bin/lib", "deps/ffmpeg/lib", "build/kosmickrisp/install-arm64/lib")
ALIASES = {"libSDL3.0.dylib": "libSDL3.dylib"}   # Homebrew's versioned install name -> the file the bundle carries


def is_macho(p):
    try:
        with open(p, "rb") as f:
            m = f.read(4)
    except OSError:
        return False
    return m in (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca")


def out(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    if r.returncode != 0 or not r.stdout.strip():
        raise RuntimeError("%s failed (rc %s): %s" % (" ".join(cmd[:2]), r.returncode, r.stderr.strip()[:200]))
    return r.stdout


def load_cmds(p):
    """-> (id or None, [deps], [rpaths])"""
    ident, deps, rps, cur = None, [], [], None
    lines = out(["otool", "-l", p]).splitlines()
    for i, l in enumerate(lines):
        s = l.strip()
        if s.startswith("cmd "):
            cur = s.split()[1]
        elif s.startswith("name ") and cur in ("LC_ID_DYLIB", "LC_LOAD_DYLIB", "LC_LOAD_WEAK_DYLIB", "LC_REEXPORT_DYLIB", "LC_LAZY_LOAD_DYLIB", "LC_LOAD_UPWARD_DYLIB"):
            v = s[5:].rsplit(" (offset", 1)[0]
            if cur == "LC_ID_DYLIB":
                ident = v
            else:
                deps.append(v)
        elif s.startswith("path ") and cur == "LC_RPATH":
            rps.append(s[5:].rsplit(" (offset", 1)[0])
    return ident, deps, rps


def foreign(path):
    return path.startswith("/") and not path.startswith(SYSTEM)


def find_leaf(root, leaf, near):
    for d in [near] + [os.path.join(root, x) for x in LIBDIRS]:
        for name in (leaf, ALIASES.get(leaf)):
            if name and os.path.isfile(os.path.join(d, name)):
                return d, name
    return None, None


def machos(root):
    for dp, dns, fns in os.walk(root):
        dns[:] = [d for d in dns if d not in ("scratch", "games")]
        for fn in fns:
            p = os.path.join(dp, fn)
            if not os.path.islink(p) and os.path.isfile(p) and is_macho(p):
                yield p


def loader_rel(p, d):
    base = "@executable_path" if not p.endswith((".dylib", ".prx", ".so")) and os.access(p, os.X_OK) else "@loader_path"
    rel = os.path.relpath(d, os.path.dirname(p))
    return base if rel == "." else base + "/" + rel


def fix(root):
    changed = 0
    for p in machos(root):
        ident, deps, rps = load_cmds(p)
        args, want = [], []
        if ident and foreign(ident):
            args += ["-id", "@rpath/" + os.path.basename(ident)]
        for dep in deps:
            if not (foreign(dep) or dep.startswith("@rpath/")):
                continue
            d, name = find_leaf(root, os.path.basename(dep), os.path.dirname(p))
            if d is None:
                if foreign(dep):
                    raise SystemExit("machofix: %s needs %s and the bundle has no %s" % (p, dep, os.path.basename(dep)))
                continue
            if foreign(dep) or name != os.path.basename(dep):
                args += ["-change", dep, "@rpath/" + name]
            r = loader_rel(p, d)
            if r not in rps and r not in want:
                want.append(r)
        for r in rps:
            if foreign(r):
                args += ["-delete_rpath", r]
        for r in want:
            args += ["-add_rpath", r]
        if args:
            subprocess.run(["install_name_tool"] + args + [p], check=True, capture_output=True)
            changed += 1
            print("machofix: %s" % os.path.relpath(p, root))
    print("machofix: %d files changed" % changed)


def resolve(v, p):
    """@loader_path/@executable_path of p -> a real path (the bundle's executables load from their own dir)."""
    for k in ("@loader_path", "@executable_path"):
        if v.startswith(k):
            return os.path.normpath(os.path.dirname(p) + v[len(k):])
    return v


def check(root):
    bad = []
    for p in machos(root):
        rel = os.path.relpath(p, root)
        try:
            ident, deps, rps = load_cmds(p)
        except RuntimeError as e:
            bad.append("%s: unreadable (%s)" % (rel, e)); continue
        for dep in deps:
            if dep.startswith(("@loader_path/", "@executable_path/")) and not os.path.isfile(resolve(dep, p)):
                bad.append("%s: %s points nowhere" % (rel, dep))
            elif not dep.startswith(("@", "/")):
                bad.append("%s: relative dependency %s" % (rel, dep))
        for v in [ident or ""] + deps + rps:
            if foreign(v):
                bad.append("%s: names %s" % (rel, v))
        for dep in deps:
            if dep.startswith("@rpath/"):
                leaf = dep[len("@rpath/"):]
                dirs = [resolve(r, p) for r in rps]
                if not any(os.path.isfile(os.path.join(d, leaf)) for d in dirs + [os.path.join(root, x) for x in LIBDIRS]):
                    bad.append("%s: %s is in no rpath dir and no bundle lib dir" % (rel, dep))
    for b in bad:
        print("machofix check: " + b)
    print("machofix check: %d problems" % len(bad))
    return 1 if bad else 0


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("fix", "check"):
        print(__doc__); sys.exit(2)
    root = os.path.abspath(sys.argv[2])
    sys.exit(fix(root) or 0 if sys.argv[1] == "fix" else check(root))
