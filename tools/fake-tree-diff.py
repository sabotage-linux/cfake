#!/usr/bin/env python3
"""Compare two build trees full of fake objects/archives/linked outputs.

The fakecc/fake++ wrappers record the full compile or link command line in
each output (text in .o files, a shell script for linked tools, archives for
.a).  This tool scans two build trees (for example a real-CMake tree and a
cfake tree built with the wrappers), matches artifacts by relative path, and
compares their recorded command lines.

Paths are normalized per tree: the build root becomes <TREE>, relative paths
are resolved against the directory inferred from the artifact path and -o
argument, and --map OLD=NEW can be used for extra source-root mappings.  This
means -I../../../src and -I/tmp/othertree/src can compare equal when they
really point at the same place.

Examples:
  tools/fake-tree-diff.py /tmp/p/real/build /tmp/p/cfake/build
  tools/fake-tree-diff.py real cfake --max-list 0 --limit 0
  tools/fake-tree-diff.py real cfake --map /tmp/real-src=/tmp/cfake-src

Exit status is 0 when the trees match, 1 when differences are found, and 2 on
usage/scan errors.
"""

import argparse
import json
import os
import posixpath
import re
import shlex
import sys
from collections import Counter


LINK_MARKER = "fakecc linked-tool stub"
PATH_VALUE_FLAGS = (
    "-isystem",
    "-iquote",
    "-idirafter",
    "-include",
    "-imacros",
    "--sysroot=",
    "-MF",
    "-MT",
    "-MQ",
    "-I",
    "-L",
    "-F",
    "-B",
    "-o",
)
SEPARATE_PATH_FLAGS = {
    "-isystem",
    "-iquote",
    "-idirafter",
    "-include",
    "-imacros",
    "-MF",
    "-MT",
    "-MQ",
    "-I",
    "-L",
    "-F",
    "-B",
}
DEP_SEPARATE_FLAGS = {"-MF", "-MT", "-MQ"}
DEP_ATTACHED_PREFIXES = ("-MF", "-MT", "-MQ")


def collapse_slashes(p):
    return re.sub(r"^/+", "/", p) if p.startswith("/") else p


def norm_abs(p):
    if not p:
        return p
    p = posixpath.normpath(p)
    return collapse_slashes(p)


_SYS_LIB_RE = re.compile(
    r"^(?:/usr/lib(?:64)?|/lib(?:64)?|/usr/local/lib)(?:/[^/]+)?/lib([^/]+?)\.(?:so(?:\.\d+)*|a)$"
)


def canonical_link_input(display, raw):
    if raw.startswith("-l") and len(raw) > 2:
        return "lib:" + raw[2:]
    m = _SYS_LIB_RE.match(display)
    if m:
        return "lib:" + m.group(1)
    return display


class TreeNormalizer:
    def __init__(self, root, mappings):
        self.root = norm_abs(os.path.abspath(root))
        self.mappings = []
        for m in mappings:
            old, sep, new = m.partition("=")
            if not sep or not old:
                raise SystemExit("fake-tree-diff: invalid --map (want OLD=NEW): %s" % m)
            self.mappings.append((norm_abs(old), new))

    def abs_to_display(self, ap):
        ap = norm_abs(ap)
        if ap == self.root:
            return "<TREE>"
        if ap.startswith(self.root + "/"):
            return "<TREE>/" + ap[len(self.root) + 1:]
        for old, new in self.mappings:
            if ap == old or ap.startswith(old + "/"):
                ap = new + ap[len(old):]
                break
        if ap == self.root:
            return "<TREE>"
        if ap.startswith(self.root + "/"):
            return "<TREE>/" + ap[len(self.root) + 1:]
        return collapse_slashes(ap)

    def path(self, value, cwd_rel):
        """Resolve a path argument against the inferred command cwd."""
        if value == "" or value == "-":
            return value
        v = value.replace("\\", "/")
        if v.startswith("/"):
            ap = norm_abs(v)
        else:
            ap = norm_abs(posixpath.join(self.root, cwd_rel, v))
        return self.abs_to_display(ap)

    def embedded(self, token, cwd_rel, origin_rel=""):
        """Normalize tree-root paths embedded in a flag, e.g. -Wl,-rpath,.."""
        # Handle -Wl path options with comma-separated arguments before
        # replacing the tree prefix so self.path() sees the real root.
        if token.startswith("-Wl,"):
            parts = token.split(",")
            _rpath_placeholder = token.startswith("-Wl,-rpath,")
            path_kind = None

            def _norm_list(part, kind):
                out = []
                for seg in part.split(":"):
                    if not seg:
                        out.append(seg)
                    elif kind in ("-rpath", "-rpath-link") and (seg.startswith("$ORIGIN") or seg.startswith("${ORIGIN}")):
                        if seg.startswith("${ORIGIN}"):
                            rel = seg[len("${ORIGIN}"):]
                        else:
                            rel = seg[len("$ORIGIN"):]
                        if rel:
                            ap = norm_abs(posixpath.join(self.root, origin_rel, rel))
                        else:
                            ap = norm_abs(posixpath.join(self.root, origin_rel))
                        out.append(self.abs_to_display(ap))
                    else:
                        out.append(self.path(seg, cwd_rel))
                return ":".join(out)

            for i in range(1, len(parts)):
                part = parts[i]
                if part in ("-rpath", "-rpath-link", "--version-script",
                            "--dynamic-list", "--exclude-libs", "-h"):
                    path_kind = part
                elif path_kind is not None:
                    if part and not part.startswith("-") and not re.fullmatch(r":+", part):
                        if path_kind in ("-rpath", "-rpath-link"):
                            parts[i] = _norm_list(part, path_kind)
                        else:
                            parts[i] = self.path(part, cwd_rel)
                    path_kind = None
                elif (part.startswith("--version-script=")
                      or part.startswith("--dynamic-list=")
                      or part.startswith("--dependency-file=")):
                    k, _, v = part.partition("=")
                    parts[i] = k + "=" + self.path(v, cwd_rel)
                elif part.startswith("-rpath=") or part.startswith("-rpath-link="):
                    k, _, v = part.partition("=")
                    parts[i] = k + "=" + _norm_list(v, k)
            token = ",".join(parts)
            if _rpath_placeholder:
                token = re.sub(r":+$", "", token)
        elif token.startswith("--sysroot="):
            token = "--sysroot=" + self.path(token[len("--sysroot="):], cwd_rel)
        if self.root in token:
            root = self.root
            out = []
            i = 0
            path_chars = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-/")
            while True:
                j = token.find(root, i)
                if j < 0:
                    out.append(token[i:])
                    break
                if j > 0 and token[j - 1] in path_chars:
                    out.append(token[i:j + len(root)])
                    i = j + len(root)
                    continue
                out.append(token[i:j])
                m = re.match(r"[A-Za-z0-9_./+\-]*", token[j + len(root):])
                suffix = m.group(0) if m else ""
                ap = norm_abs(root + suffix)
                out.append(self.abs_to_display(ap))
                i = j + len(root) + len(suffix)
            token = "".join(out)
        return token


def raw_plain_args(argv):
    """Yield likely input/source arguments without resolving them."""
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "-o" or a in SEPARATE_PATH_FLAGS:
            i += 2
            continue
        if a in DEP_SEPARATE_FLAGS:
            i += 2
            continue
        if a.startswith("-"):
            i += 1
            continue
        yield a
        i += 1


def infer_cwd(root, artifact_rel, out_raw, argv, known_by_base):
    """Infer the directory (relative to root) the recorded command ran in.

    Real CMake often runs link commands from the target source directory and
    writes -o ../../lib/foo.so, while cfake commands run from the build root
    or a target build directory.  Match the recorded output/input spellings
    against the artifact paths that actually exist in this tree.
    """
    target = artifact_rel.replace("\\", "/")

    def valid(d):
        if not out_raw:
            return True
        raw = out_raw.replace("\\", "/")
        if raw.startswith("/"):
            rootp = norm_abs(os.path.abspath(root))
            return norm_abs(raw) == rootp + "/" + target
        return posixpath.normpath(posixpath.join(d, raw)) == target

    if out_raw:
        raw = out_raw.replace("\\", "/")
        if not raw.startswith("/"):
            ro = posixpath.normpath(raw)
            if ro and not ro.startswith("../") and ro != "..":
                if target == ro:
                    if valid(""):
                        return ""
                elif target.endswith("/" + ro):
                    d = target[:-len(ro) - 1]
                    if valid(d):
                        return d

    # For copied artifacts (post-build copy of an object), the -o spelling
    # may identify the original build-tree object rather than this copy.
    if out_raw:
        raw_o = out_raw.replace("\\", "/")
        if not raw_o.startswith("/"):
            ro_o = posixpath.normpath(raw_o)
            if ro_o and not ro_o.startswith("../") and ro_o != "..":
                base_o = posixpath.basename(ro_o)
                for key in known_by_base.get(base_o, ()):
                    if key == ro_o:
                        return ""
                    if key.endswith("/" + ro_o):
                        return key[:-len(ro_o) - 1]

    for arg in raw_plain_args(argv):
        if not arg or arg.startswith("/") or arg.startswith("-"):
            continue
        ar = posixpath.normpath(arg.replace("\\", "/"))
        if not ar or ar == "." or ar.startswith("../") or ar == "..":
            continue
        base = posixpath.basename(ar)
        for key in known_by_base.get(base, ()):
            if key == ar:
                d = ""
            elif key.endswith("/" + ar):
                d = key[:-len(ar) - 1]
            else:
                continue
            if valid(d):
                return d

    # Fallback: artifact path suffix candidates.
    candidates = [""]
    cur = ""
    for part in target.split("/")[:-1]:
        cur = part if not cur else cur + "/" + part
        candidates.append(cur)
    raw = (out_raw or "").replace("\\", "/")
    for c in sorted(candidates, key=len, reverse=True):
        if raw and not raw.startswith("/") and posixpath.normpath(posixpath.join(c, raw)) == target:
            return c

    # Output paths like ../../../../lib/libfoo.so may come from a deep
    # subdirectory that is not a prefix of the artifact path. Try existing
    # directory prefixes of build artifacts and score them by how many
    # relative response/input arguments resolve to real files.
    if raw and not raw.startswith("/") and raw.startswith("../"):
        cand_dirs = {""}
        for keys in known_by_base.values():
            for key in keys:
                cur = ""
                for part in key.split("/")[:-1]:
                    cur = part if not cur else cur + "/" + part
                    cand_dirs.add(cur)
        rel_args = []
        for arg in raw_plain_args(argv):
            if not arg or arg.startswith("/") or arg.startswith("-"):
                continue
            if arg.startswith("@") and len(arg) > 1:
                arg = arg[1:]
            rel_args.append(arg)
        scored = []
        for d in cand_dirs:
            if not valid(d):
                continue
            score = 0
            for arg in rel_args:
                ap = posixpath.normpath(posixpath.join(root, d, arg.replace("\\", "/")))
                if os.path.exists(ap):
                    score += 1
            if score > 0:
                scored.append((score, d))
        if scored:
            scored.sort(key=lambda x: (-x[0], x[1]))
            return scored[0][1]

    # Copied link stubs (post-build copy of a linked library) carry the
    # original link command, whose output spelling matches the original
    # artifact rather than the copied path. Infer cwd from an input that
    # identifies an existing build artifact.
    best = None
    best_len = -1
    for arg in raw_plain_args(argv):
        if not arg or arg.startswith("/") or arg.startswith("-"):
            continue
        ar = posixpath.normpath(arg.replace("\\", "/"))
        if not ar or ar == "." or ar.startswith("../") or ar == "..":
            continue
        base = posixpath.basename(ar)
        for key in known_by_base.get(base, ()):
            if key == ar:
                d = ""
            elif key.endswith("/" + ar):
                d = key[:-len(ar) - 1]
            else:
                continue
            if len(key) > best_len:
                best = d
                best_len = len(key)
    if best is not None:
        return best
    return ""


def find_output_arg(argv):
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "-o":
            return argv[i + 1] if i + 1 < len(argv) else None
        if a.startswith("-o") and len(a) > 2:
            return a[2:]
        i += 1
    return None


def _split_response_text(text):
    try:
        return shlex.split(text, posix=True)
    except ValueError:
        return text.split()


def expand_response_files(argv, root, cwd_rel, depth=0):
    """Inline @response-file arguments using paths relative to the command cwd."""
    if depth > 4:
        return argv
    out = []
    for idx, tok in enumerate(argv):
        if idx > 0 and tok.startswith("@") and len(tok) > 1:
            raw = tok[1:]
            if raw.startswith("/"):
                ap = norm_abs(raw)
            else:
                ap = norm_abs(posixpath.join(root, cwd_rel, raw))
            try:
                with open(ap, "r", encoding="utf-8", errors="replace") as f:
                    data = f.read(16 * 1024 * 1024)
            except (OSError, ValueError):
                out.append(tok)
                continue
            toks = _split_response_text(data)
            out.extend(expand_response_files(toks, root, cwd_rel, depth + 1))
        else:
            out.append(tok)
    return out


def parse_command(line, root, artifact_rel, known_by_base):
    """Parse a recorded command line into comparable structured parts."""
    try:
        argv = shlex.split(line, posix=True)
    except ValueError:
        argv = line.split()
    if not argv:
        return None
    out_raw = find_output_arg(argv)
    cwd_rel = infer_cwd(root, artifact_rel, out_raw, argv, known_by_base)
    argv = expand_response_files(argv, root, cwd_rel)
    norm = TreeNormalizer(root, _ACTIVE_MAPPINGS)
    include_dirs = []
    for _idx, _a in enumerate(argv):
        _v = None
        if _a in ("-I", "-isystem", "-iquote") and _idx + 1 < len(argv):
            _v = argv[_idx + 1]
        elif _a.startswith("-I") and len(_a) > 2:
            _v = _a[2:]
        elif _a.startswith("-isystem") and len(_a) > 8:
            _v = _a[8:]
        if _v:
            if _v.startswith("/"):
                include_dirs.append(norm_abs(_v))
            else:
                include_dirs.append(norm_abs(posixpath.join(root, cwd_rel, _v)))

    def _inc_header_path(val):
        v = val.replace("\\", "/")
        if v == "" or v.startswith("/"):
            return norm.path(val, cwd_rel)
        for _base in [norm_abs(posixpath.join(root, cwd_rel))] + include_dirs:
            _ap = norm_abs(posixpath.join(_base, v))
            if os.path.isfile(_ap):
                return norm.abs_to_display(_ap)
        return v

    compiler = os.path.basename(argv[0])
    kind = "compile"
    # A command with sources and -c is a compile; otherwise treat as link.
    if "-c" not in argv and "-S" not in argv and "-E" not in argv and "-M" not in argv and "-MM" not in argv:
        kind = "link"

    flags = Counter()
    depflags = Counter()
    inputs = []
    sources = []
    output = None
    i = 1
    while i < len(argv):
        a = argv[i]
        if a == "-o":
            if i + 1 < len(argv):
                output = norm.path(argv[i + 1], cwd_rel)
                i += 2
                continue
            i += 1
            continue
        if a.startswith("-o") and len(a) > 2:
            output = norm.path(a[2:], cwd_rel)
            i += 1
            continue
        if a == "-z" and i + 1 < len(argv):
            flags["-z " + argv[i + 1]] += 1
            i += 2
            continue

        # Dependency bookkeeping flags (optional noise in comparisons).
        if a in ("-MD", "-MMD"):
            depflags[a] += 1
            i += 1
            continue
        if a in DEP_SEPARATE_FLAGS:
            val = argv[i + 1] if i + 1 < len(argv) else ""
            depflags[a + " " + norm.path(val, cwd_rel)] += 1
            i += 2
            continue
        matched_dep = False
        for pf in DEP_ATTACHED_PREFIXES:
            if a.startswith(pf) and len(a) > len(pf):
                depflags[pf + " " + norm.path(a[len(pf):], cwd_rel)] += 1
                matched_dep = True
                break
        if matched_dep:
            i += 1
            continue

        # Options taking a separate or attached path.
        handled = False
        for pf in PATH_VALUE_FLAGS:
            if pf.endswith("="):
                if a.startswith(pf):
                    flags[pf + norm.path(a[len(pf):], cwd_rel)] += 1
                    handled = True
                    break
                continue
            if pf.startswith("--"):
                continue
            if a == pf:
                val = argv[i + 1] if i + 1 < len(argv) else ""
                if pf in ("-include", "-imacros"):
                    flags[pf + " " + _inc_header_path(val)] += 1
                else:
                    flags[pf + norm.path(val, cwd_rel)] += 1
                i += 2
                handled = True
                break
            if a.startswith(pf) and len(a) > len(pf):
                flags[pf + norm.path(a[len(pf):], cwd_rel)] += 1
                i += 1
                handled = True
                break
        if handled:
            continue

        if a in ("-Wl,--version-script",):
            # Rare separate form; normalize next argument.
            val = argv[i + 1] if i + 1 < len(argv) else ""
            flags[a + " " + norm.path(val, cwd_rel)] += 1
            i += 2
            continue

        if a.startswith("-l") and len(a) > 2 and kind != "compile":
            inputs.append("lib:" + a[2:])
            i += 1
            continue

        if a.startswith("-"):
            flags[norm.embedded(a, cwd_rel, posixpath.dirname(artifact_rel))] += 1
            i += 1
            continue

        if kind == "compile":
            sources.append(norm.path(a, cwd_rel))
        else:
            inputs.append(canonical_link_input(norm.path(a, cwd_rel), a))
        i += 1

    return {
        "kind": kind,
        "compiler": compiler,
        "flags": flags,
        "depflags": depflags,
        "sources": tuple(sources),
        "inputs": tuple(inputs),
        "output": output,
        "cwd": cwd_rel,
    }


def read_first_line(path, limit=4 * 1024 * 1024):
    try:
        with open(path, "rb") as f:
            data = f.readline(limit)
        return data.decode("utf-8", "replace").rstrip("\r\n")
    except OSError:
        return None


def parse_fake_link(path):
    try:
        with open(path, "rb") as f:
            first = f.readline(1024).decode("utf-8", "replace").rstrip("\r\n")
            if not first.startswith("#!"):
                return None
            second = f.readline(4 * 1024 * 1024).decode("utf-8", "replace").rstrip("\r\n")
            third = f.readline(1024).decode("utf-8", "replace")
    except OSError:
        return None
    if LINK_MARKER not in third and LINK_MARKER not in second:
        # Some stubs may put marker on line 2 with a short comment; check file head.
        try:
            with open(path, "rb") as f:
                head = f.read(4096).decode("utf-8", "replace")
        except OSError:
            return None
        if LINK_MARKER not in head:
            return None
    if second.startswith("# "):
        return second[2:]
    return None


def ar_members(path):
    """Return member names from a GNU/BSD ar archive."""
    members = []
    try:
        with open(path, "rb") as f:
            if f.read(8) != b"!<arch>\n":
                return None
            longnames = b""
            while True:
                hdr = f.read(60)
                if len(hdr) < 60:
                    break
                if hdr[58:60] != b"`\n":
                    break
                raw_name = hdr[:16].decode("latin1").rstrip()
                size_field = hdr[48:58].decode("latin1").strip()
                try:
                    size = int(size_field or "0")
                except ValueError:
                    break
                data_off = f.tell()
                name = raw_name
                if raw_name == "//":
                    longnames = f.read(size)
                elif raw_name in ("/", "/SYM64/", "__.SYMDEF", "__.SYMDEF SORTED"):
                    pass
                else:
                    if raw_name.startswith("#1/"):
                        try:
                            nlen = int(raw_name[3:])
                        except ValueError:
                            nlen = 0
                        data = f.read(nlen)
                        name = data.decode("utf-8", "replace").rstrip("\x00")
                    elif raw_name.startswith("/") and raw_name[1:].isdigit():
                        off = int(raw_name[1:])
                        tail = longnames[off:]
                        end = tail.find(b"/\n")
                        if end < 0:
                            end = tail.find(b"\n")
                        if end < 0:
                            end = len(tail)
                        name = tail[:end].decode("utf-8", "replace")
                    else:
                        name = raw_name
                        if name.endswith("/"):
                            name = name[:-1]
                    if name and name not in ("/", "//"):
                        members.append(name)
                f.seek(data_off + size + (size % 2))
    except (OSError, ValueError):
        return None
    return members


def scan_tree(root, mappings):
    _ACTIVE_MAPPINGS[:] = mappings
    root_abs = os.path.abspath(root)
    artifacts = {}
    for dirpath, dirnames, filenames in os.walk(root_abs, followlinks=False):
        # Do not descend into symlinked directories or CMake's ephemeral
        # check_ipo_supported scratch directories (real CMake leaves the
        # probe artifacts behind in _CMakeLTOTest-*; cfake has no such
        # leftover because it runs probes elsewhere).
        dirnames[:] = [d for d in dirnames
                       if not os.path.islink(os.path.join(dirpath, d))
                       and not d.startswith("_CMakeLTOTest-")]
        for name in filenames:
            if not (name.endswith((".o", ".a", ".elf")) or ".so" in name):
                continue
            fp = os.path.join(dirpath, name)
            rel = os.path.relpath(fp, root_abs).replace(os.sep, "/")
            try:
                st = os.lstat(fp)
            except OSError:
                continue
            if os.path.islink(fp):
                try:
                    target = os.readlink(fp).replace("\\", "/")
                except OSError:
                    continue
                artifacts[rel] = {"kind": "symlink", "target": target}
                continue
            if not os.path.isfile(fp):
                continue
            try:
                with open(fp, "rb") as f:
                    magic = f.read(8)
            except OSError:
                continue
            if magic == b"!<arch>\n":
                members = ar_members(fp) or []
                artifacts[rel] = {"kind": "archive", "members": members, "size": st.st_size}
                continue
            if magic.startswith(b"\x7fELF"):
                artifacts[rel] = {"kind": "binary_or_empty", "size": st.st_size}
                continue
            if name.endswith(".o") and not magic.startswith(b"#!/"):
                line = read_first_line(fp)
                if line and "\x00" not in line and (line.startswith("/") or "fake" in line or "/" in line):
                    artifacts[rel] = {"kind": "object", "raw": line}
                    continue
                artifacts[rel] = {"kind": "binary_or_empty", "size": st.st_size}
                continue
            link_line = parse_fake_link(fp)
            if link_line is not None:
                artifacts[rel] = {"kind": "link", "raw": link_line}
                continue
            if name.endswith(".a"):
                members = ar_members(fp)
                artifacts[rel] = {"kind": "archive", "members": members or [], "size": st.st_size}
                continue
            artifacts[rel] = {"kind": "binary", "size": st.st_size}

    # Pass 2: parse recorded commands now that all artifact paths are known.
    known_by_base = {}
    for rel in artifacts:
        known_by_base.setdefault(posixpath.basename(rel), []).append(rel)
    for rel, art in list(artifacts.items()):
        raw = art.pop("raw", None)
        if raw is None:
            continue
        cmd = parse_command(raw, root_abs, rel, known_by_base)
        if cmd:
            art["cmd"] = cmd
        else:
            art.clear()
            art.update({"kind": "binary", "size": 0})
    return artifacts


_ACTIVE_MAPPINGS = []


def counter_diff(left, right):
    return left - right, right - left


def short(s, n=180):
    s = str(s)
    return s if len(s) <= n else s[:n - 3] + "..."


def fmt_counter(c, max_items=12):
    items = []
    for k, v in sorted(c.items(), key=lambda kv: (-kv[1], str(kv[0]))):
        if max_items and len(items) >= max_items:
            break
        items.append("%s%s" % (short(k), (" [x%d]" % v) if v > 1 else ""))
    return ", ".join(items)


def compare_trees(real_root, cfake_root, mappings, include_depflags=False):
    _ACTIVE_MAPPINGS[:] = mappings
    real = scan_tree(real_root, mappings)
    cfake = scan_tree(cfake_root, mappings)
    real_keys = set(real)
    cfake_keys = set(cfake)
    missing = sorted(real_keys - cfake_keys)
    extra = sorted(cfake_keys - real_keys)
    common = sorted(real_keys & cfake_keys)

    diffs = []
    agg = {
        "compiler": Counter(),
        "kind": Counter(),
        "source_missing": Counter(),
        "source_extra": Counter(),
        "input_missing": Counter(),
        "input_extra": Counter(),
        "flag_missing": Counter(),
        "flag_extra": Counter(),
        "depflag_missing": Counter(),
        "depflag_extra": Counter(),
        "member_missing": Counter(),
        "member_extra": Counter(),
        "archive_order": 0,
        "symlink_target": 0,
        "differing_artifacts": 0,
    }

    for rel in common:
        a = real[rel]
        b = cfake[rel]
        d = {"path": rel, "kind": a["kind"], "diffs": {}}
        if a["kind"] != b["kind"]:
            d["diffs"]["kind"] = {"real": a["kind"], "cfake": b["kind"]}
            agg["kind"]["%s -> %s" % (a["kind"], b["kind"])] += 1
        elif a["kind"] == "archive":
            am = a.get("members") or []
            bm = b.get("members") or []
            ac, bc = Counter(am), Counter(bm)
            miss, ext = counter_diff(ac, bc)
            if miss or ext:
                d["diffs"]["missing_members"] = sorted(miss.elements())
                d["diffs"]["extra_members"] = sorted(ext.elements())
                for x, n in miss.items():
                    agg["member_missing"][x] += n
                for x, n in ext.items():
                    agg["member_extra"][x] += n
            elif am != bm:
                d["diffs"]["member_order"] = True
                agg["archive_order"] += 1
        elif a["kind"] == "symlink":
            if a.get("target") != b.get("target"):
                d["diffs"]["target"] = {"real": a.get("target"), "cfake": b.get("target")}
                agg["symlink_target"] += 1
        elif a["kind"] in ("object", "link"):
            ca = a.get("cmd")
            cb = b.get("cmd")
            if not ca or not cb:
                if bool(ca) != bool(cb):
                    d["diffs"]["command"] = {"real": bool(ca), "cfake": bool(cb)}
            else:
                if ca["compiler"] != cb["compiler"]:
                    d["diffs"]["compiler"] = [ca["compiler"], cb["compiler"]]
                    agg["compiler"]["%s != %s" % (ca["compiler"], cb["compiler"])] += 1
                if ca["sources"] != cb["sources"]:
                    d["diffs"]["sources"] = {"real": list(ca["sources"]), "cfake": list(cb["sources"])}
                    ac, bc = Counter(ca["sources"]), Counter(cb["sources"])
                    miss, ext = counter_diff(ac, bc)
                    for x, n in miss.items():
                        agg["source_missing"][x] += n
                    for x, n in ext.items():
                        agg["source_extra"][x] += n
                ia, ib = set(ca["inputs"]), set(cb["inputs"])
                miss, ext = ia - ib, ib - ia
                if miss or ext:
                    d["diffs"]["input_missing"] = {x: 1 for x in miss}
                    d["diffs"]["input_extra"] = {x: 1 for x in ext}
                    for x in miss:
                        agg["input_missing"][x] += 1
                    for x in ext:
                        agg["input_extra"][x] += 1
                fa, fb = set(ca["flags"]), set(cb["flags"])
                fm = {x: 1 for x in fa - fb}
                fe = {x: 1 for x in fb - fa}
                if fm or fe:
                    d["diffs"]["flag_missing"] = fm
                    d["diffs"]["flag_extra"] = fe
                    for x in fm:
                        agg["flag_missing"][x] += 1
                    for x in fe:
                        agg["flag_extra"][x] += 1
                if include_depflags:
                    dm, de = counter_diff(ca["depflags"], cb["depflags"])
                    if dm or de:
                        d["diffs"]["depflag_missing"] = dict(dm)
                        d["diffs"]["depflag_extra"] = dict(de)
                        for x, n in dm.items():
                            agg["depflag_missing"][x] += n
                        for x, n in de.items():
                            agg["depflag_extra"][x] += n
        else:
            # Binary/opaque: compare existence/size only.
            if a.get("size") != b.get("size"):
                d["diffs"]["size"] = {"real": a.get("size"), "cfake": b.get("size")}
        if d["diffs"]:
            agg["differing_artifacts"] += 1
            diffs.append(d)
    return {
        "real": real,
        "cfake": cfake,
        "missing": missing,
        "extra": extra,
        "common": len(common),
        "diffs": diffs,
        "aggregate": agg,
    }


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("real", help="tree produced by real cmake (with fakecc/fake++ wrappers)")
    ap.add_argument("cfake", help="tree produced by cfake (with fakecc/fake++ wrappers)")
    ap.add_argument("--map", action="append", default=[], metavar="OLD=NEW",
                    help="rewrite absolute path prefix OLD to NEW before comparison")
    ap.add_argument("--limit", type=int, default=25,
                    help="max differing common artifacts to detail (0 = all, default 25)")
    ap.add_argument("--max-list", type=int, default=60,
                    help="max missing/extra paths to list (0 = all, default 60)")
    ap.add_argument("--top", type=int, default=25,
                    help="max aggregate flags per section (0 = all, default 25)")
    ap.add_argument("--depflags", action="store_true",
                    help="also compare -MD/-MF/-MT dependency flags")
    ap.add_argument("--json", action="store_true", help="emit machine-readable JSON")
    args = ap.parse_args(argv)

    for p in (args.real, args.cfake):
        if not os.path.isdir(p):
            ap.error("not a directory: %s" % p)

    res = compare_trees(args.real, args.cfake, args.map, include_depflags=args.depflags)
    real = res["real"]
    cfake = res["cfake"]
    agg = res["aggregate"]
    missing = res["missing"]
    extra = res["extra"]

    if args.json:
        out = {
            "real": os.path.abspath(args.real),
            "cfake": os.path.abspath(args.cfake),
            "real_count": len(real),
            "cfake_count": len(cfake),
            "common_count": res["common"],
            "missing": missing,
            "extra": extra,
            "aggregate": {k: (dict(v) if isinstance(v, Counter) else v) for k, v in agg.items()},
            "diffs": res["diffs"] if args.limit == 0 else res["diffs"][:args.limit],
        }
        print(json.dumps(out, indent=2, sort_keys=True))
    else:
        by_kind = Counter(v["kind"] for v in real.values())
        print("real tree:  %s (%d artifacts)" % (os.path.abspath(args.real), len(real)))
        print("cfake tree: %s (%d artifacts)" % (os.path.abspath(args.cfake), len(cfake)))
        print("common: %d  missing in cfake: %d  extra in cfake: %d  differing: %d" % (
            res["common"], len(missing), len(extra), agg["differing_artifacts"]))
        if by_kind:
            print("real kinds: " + ", ".join("%s=%d" % (k, v) for k, v in sorted(by_kind.items())))

        def print_paths(title, paths):
            if not paths:
                return
            print("\n%s (%d):" % (title, len(paths)))
            limit = len(paths) if args.max_list == 0 else min(len(paths), args.max_list)
            for p in paths[:limit]:
                kind = (real.get(p) or cfake.get(p) or {}).get("kind", "?")
                print("  %s  [%s]" % (p, kind))
            if limit < len(paths):
                print("  ... (%d more; use --max-list 0)" % (len(paths) - limit))

        print_paths("Missing in cfake", missing)
        print_paths("Extra in cfake", extra)

        def print_agg(title, c, fmt=str):
            if not c:
                return
            print("\n%s:" % title)
            top = len(c) if args.top == 0 else min(len(c), args.top)
            for k, v in sorted(c.items(), key=lambda kv: (-kv[1], str(kv[0])))[:top]:
                print("  [x%d] %s" % (v, fmt(k)))
            if top < len(c):
                print("  ... (%d more; use --top 0)" % (len(c) - top))

        if agg["compiler"]:
            print_agg("Compiler differences", agg["compiler"])
        if agg["kind"]:
            print_agg("Artifact kind differences", agg["kind"])
        if agg["source_missing"] or agg["source_extra"]:
            print_agg("Missing source arguments", agg["source_missing"], short)
            print_agg("Extra source arguments", agg["source_extra"], short)
        if agg["input_missing"] or agg["input_extra"]:
            print_agg("Missing link inputs", agg["input_missing"], short)
            print_agg("Extra link inputs", agg["input_extra"], short)
        if agg["flag_missing"] or agg["flag_extra"]:
            print_agg("Missing flags (aggregated over artifacts)", agg["flag_missing"], short)
            print_agg("Extra flags (aggregated over artifacts)", agg["flag_extra"], short)
        if agg["depflag_missing"] or agg["depflag_extra"]:
            print_agg("Missing dependency flags", agg["depflag_missing"], short)
            print_agg("Extra dependency flags", agg["depflag_extra"], short)
        if agg["member_missing"] or agg["member_extra"]:
            print_agg("Missing archive members", agg["member_missing"], short)
            print_agg("Extra archive members", agg["member_extra"], short)
        if agg["archive_order"]:
            print("\nArchives with same members but different order: %d" % agg["archive_order"])
        if agg["symlink_target"]:
            print("\nSymlinks with different targets: %d" % agg["symlink_target"])

        if res["diffs"]:
            print("\nDiffering artifacts (showing %s):" % (
                "all" if args.limit == 0 else str(min(len(res["diffs"]), args.limit))))
            lim = len(res["diffs"]) if args.limit == 0 else min(len(res["diffs"]), args.limit)
            for d in res["diffs"][:lim]:
                print("  %s [%s]" % (d["path"], d["kind"]))
                dd = d["diffs"]
                if "kind" in dd:
                    print("    kind: real=%s cfake=%s" % (dd["kind"]["real"], dd["kind"]["cfake"]))
                if "compiler" in dd:
                    print("    compiler: real=%s cfake=%s" % tuple(dd["compiler"]))
                if "sources" in dd:
                    print("    sources: real=%s cfake=%s" % (
                        [short(x) for x in dd["sources"]["real"]],
                        [short(x) for x in dd["sources"]["cfake"]]))
                if "input_missing" in dd:
                    print("    missing inputs: %s" % fmt_counter(Counter(dd["input_missing"]), max_items=args.top or 0))
                if "input_extra" in dd:
                    print("    extra inputs: %s" % fmt_counter(Counter(dd["input_extra"]), max_items=args.top or 0))
                if "flag_missing" in dd:
                    print("    missing flags: %s" % fmt_counter(Counter(dd["flag_missing"]), max_items=args.top or 0))
                if "flag_extra" in dd:
                    print("    extra flags: %s" % fmt_counter(Counter(dd["flag_extra"]), max_items=args.top or 0))
                if "depflag_missing" in dd:
                    print("    missing depflags: %s" % fmt_counter(Counter(dd["depflag_missing"]), max_items=args.top or 0))
                if "depflag_extra" in dd:
                    print("    extra depflags: %s" % fmt_counter(Counter(dd["depflag_extra"]), max_items=args.top or 0))
                if "missing_members" in dd:
                    print("    missing members: %s" % short(", ".join(dd["missing_members"]), 300))
                if "extra_members" in dd:
                    print("    extra members: %s" % short(", ".join(dd["extra_members"]), 300))
                if "member_order" in dd:
                    print("    member order differs")
                if "target" in dd:
                    print("    target: real=%s cfake=%s" % (dd["target"]["real"], dd["target"]["cfake"]))
                if "size" in dd:
                    print("    size: real=%s cfake=%s" % (dd["size"]["real"], dd["size"]["cfake"]))
                if "command" in dd:
                    print("    command presence: real=%s cfake=%s" % (
                        dd["command"]["real"], dd["command"]["cfake"]))
            if lim < len(res["diffs"]):
                print("  ... (%d more; use --limit 0)" % (len(res["diffs"]) - lim))

    return 1 if (missing or extra or res["diffs"]) else 0


if __name__ == "__main__":
    sys.exit(main())
