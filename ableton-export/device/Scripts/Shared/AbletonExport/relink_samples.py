#!/usr/bin/python3
"""Finds the samples a Maschine+ project can't locate and points the project at them.

Maschine stores every sample as a path. When a project was saved on the Mac (SD card mounted as
/Volumes/..., or the library in /Users/Shared/...) or a library folder was renamed, those paths
don't exist on the Maschine and it asks you to locate each sample by hand. This script searches
the Maschine for each missing file (by name, preferring the copy whose folders match the old
path best), then rewrites the paths in the .mxprj file. Nothing else in the project changes.

  relink_samples.py [--project NAME | --open] [--apply]

--open: only the project open on the Maschine. Runs on the Mac (over SSH) or on the Maschine itself
(File > EXPORT > SAMPLES; backups then go to SD card/Native Instruments/Relink Backups).

Without --apply it only reports. With --apply it first backs the original up on this Mac
(~/Music/Maschine Relink Backups/<date>/), then replaces the project on the Maschine and, if that
project is open there, reopens it: unless it has unsaved changes of your own (a project that
loaded only partly because of the missing samples is reopened anyway; Maschine says not to save it).

Over Wi-Fi: SSH to the Maschine for the files, its MCP server (port 3019) for the open project.
Output lines for the app (fields separated by tabs):
  PROJECT name missing fixable | FIX name old new | NOTFOUND name path | AMBIGUOUS name path count
  PARTIAL name (open on the Maschine, partly loaded: --apply reopens it)
  FIXED name count | BACKUP folder | RELOADED name | OPEN name | WARN text | ERROR text | NOTHING text
"""
import io, json, os, re, shlex, struct, subprocess, sys, tarfile, tempfile, time

LOCAL = os.path.isdir("/ni/content")  # running on the Maschine itself (File > EXPORT > SAMPLES)
HOSTS = ["127.0.0.1"] if LOCAL else os.environ.get("MASCHINE_HOST", "maschine-plus.local").split()
SSH_OPTS = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=6", "-o", "ServerAliveInterval=10"]
SD = "/run/media/mmcblk0p1"
PROJECT_DIRS = [SD + "/Native Instruments/Maschine 3/Projects", SD + "/Native Instruments/Maschine 2/Projects"]
SEARCH_ROOTS = ["/run/media", "/ni/content"]       # SD card, USB drives, internal factory content
AUDIO = (".wav", ".aif", ".aiff", ".flac", ".mp3", ".ogg")
if LOCAL:
    BACKUPS = SD + "/Native Instruments/Relink Backups"
    CACHE = "/tmp/maschine-relink.json"
else:
    BACKUPS = os.path.expanduser("~/Music/Maschine Relink Backups")
    CACHE = os.path.expanduser("~/Library/Caches/maschine-relink.json")  # what the last report found
AVOID = ("/ableton exports/", "/.relink", "/.trash", "/recycle")  # copies, not originals

def out(kind, *fields):
    print("\t".join([kind] + [str(f).replace("\n", " ").replace("\t", " ") for f in fields]))
    sys.stdout.flush()

# ---------------------------------------------------------------- device access
class Device:
    def __init__(self):
        self.host = None
        if LOCAL:
            return
        for h in HOSTS:
            if subprocess.run(["ssh"] + SSH_OPTS + ["root@" + h, "true"], stdin=subprocess.DEVNULL,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
                self.host = h
                return
        raise RuntimeError("The Maschine+ is not reachable. Is it switched on, in the same Wi-Fi, "
                           "and is SSH enabled (Settings > System)?")

    def run(self, script, data=b"", timeout=900):
        cmd = ["sh", "-c", script] if LOCAL else ["ssh"] + SSH_OPTS + ["root@" + self.host, script]
        r = subprocess.run(cmd, input=data,
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
        if r.returncode != 0:
            raise RuntimeError("Maschine: " + (r.stderr.decode("utf-8", "replace").strip() or "command failed"))
        return r.stdout

    def lines(self, script, data=b"", timeout=900):
        return [l for l in self.run(script, data, timeout).decode("utf-8", "replace").split("\n") if l]

    def existing(self, paths):
        """The paths that exist on the Maschine (one SSH call; lookups there ignore case on the SD card)."""
        if not paths:
            return set()
        data = "".join(p + "\n" for p in paths).encode()
        return set(self.lines('while IFS= read -r p; do [ -f "$p" ] && printf "%s\\n" "$p"; done; true', data))

    def find_by_name(self, names):
        """{lowercase file name: [paths]} for every file on the Maschine with one of these names."""
        hits = {}
        names = sorted(set(names))
        for i in range(0, len(names), 200):
            batch = names[i:i + 200]
            expr = " -o ".join("-iname " + shlex.quote(re.sub(r"([][*?\\])", r"\\\1", n)) for n in batch)
            script = "find %s -type f \\( %s \\) 2>/dev/null; true" % (
                " ".join(shlex.quote(r) for r in SEARCH_ROOTS), expr)
            for p in self.lines(script):
                hits.setdefault(os.path.basename(p).lower(), []).append(p)
        return hits

class Mcp:
    """Maschine's own MCP server (port 3019). On the Mac through curl: macOS lets curl reach the local
    network without asking, Python would need a permission. On the Maschine plain HTTP to itself."""
    def __init__(self, host):
        self.url, self.session = "http://%s:3019/mcp" % host, None
        self._post({"jsonrpc": "2.0", "id": 0, "method": "initialize",
                    "params": {"protocolVersion": "2025-03-26", "capabilities": {},
                               "clientInfo": {"name": "relink-samples", "version": "1"}}}, 6)
        self._post({"jsonrpc": "2.0", "method": "notifications/initialized"}, 6)

    def _post(self, body, timeout=120):
        headers = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
        if self.session:
            headers["Mcp-Session-Id"] = self.session
        if LOCAL:
            import urllib.request
            req = urllib.request.Request(self.url, json.dumps(body).encode(), headers, method="POST")
            with urllib.request.urlopen(req, timeout=timeout) as r:
                self.session = r.headers.get("Mcp-Session-Id") or self.session
                data = r.read().decode()
        else:
            cmd = ["/usr/bin/curl", "-s", "-S", "-m", str(timeout), "-D", "-", "-X", "POST", self.url,
                   "--data-binary", "@-"]
            for k, v in headers.items():
                cmd += ["-H", "%s: %s" % (k, v)]
            r = subprocess.run(cmd, input=json.dumps(body).encode(), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            if r.returncode != 0:
                raise RuntimeError(r.stderr.decode().strip() or "curl failed")
            head, _, data = r.stdout.decode().partition("\r\n\r\n")
            for line in head.split("\r\n"):
                if line.lower().startswith("mcp-session-id:"):
                    self.session = line.split(":", 1)[1].strip()
        if not data.strip():
            return None
        if data.lstrip().startswith(("event:", "data:")):
            data = "\n".join(l[5:] for l in data.splitlines() if l.startswith("data:"))
        return json.loads(data)

    def call(self, tool, **args):
        r = self._post({"jsonrpc": "2.0", "id": int(time.time() * 1000) % 100000000, "method": "tools/call",
                        "params": {"name": tool, "arguments": args}})
        if "error" in r:
            raise RuntimeError("%s: %s" % (tool, r["error"].get("message")))
        res = r["result"]
        text = "".join(c.get("text", "") for c in res.get("content", []) if c.get("type") == "text")
        if res.get("isError"):
            raise RuntimeError("%s: %s" % (tool, text))
        try:
            return json.loads(text)
        except ValueError:
            return text

def maschine_mcp():
    for h in HOSTS:
        try:
            return Mcp(h)
        except Exception:
            pass
    return None

# ---------------------------------------------------------------- .mxprj container
# A project is a tree of "hsin" items and "DSIN" frames, each starting with its u64 size. The sample
# paths sit in the project data frame as strings: 0x01, one length byte, UTF-8 bytes. The project data frame also starts with the archive's length (u64, then u32).
class BadFile(Exception):
    pass

def _u32(d, o): return struct.unpack_from("<I", d, o)[0]
def _u64(d, o): return struct.unpack_from("<Q", d, o)[0]

def _item(d, o, end, sizes):
    size = _u64(d, o)
    if d[o + 12:o + 16] != b"hsin" or size < 48 or o + size > end:
        raise BadFile("no item at %#x" % o)
    sizes.append((o, o + size))
    p = _frame(d, o + 40, o + size, sizes)
    count = _u32(d, p + 4)
    p += 8
    for _ in range(count):
        p = _item(d, p + 12, o + size, sizes)
    if p != o + size:
        raise BadFile("item at %#x has %d stray bytes" % (o, o + size - p))
    return p

def _frame(d, o, end, sizes):
    size = _u64(d, o)
    if d[o + 8:o + 12] != b"DSIN" or size < 20 or o + size > end:
        raise BadFile("no frame at %#x" % o)
    sizes.append((o, o + size))
    if _u32(d, o + 12) != 1:
        _frame(d, o + 20, o + size, sizes)
    return o + size

def size_fields(d):
    """(start, end) of every item and frame; its u64 size is at start. Raises BadFile unless the
    tree accounts for every byte of the file."""
    sizes = []
    if _item(d, 0, len(d), sizes) != len(d):
        raise BadFile("trailing bytes")
    return sizes

def archive_lengths(d):
    """The project data frame starts its archive with a u64 length and a u32 length (u64 - 4);
    both cover the archive and must change with it. [(offset of the u64, end it covers)]."""
    found = []
    for s, e in size_fields(d):
        if d[s + 8:s + 12] != b"DSIN" or _u32(d, s + 12) == 1:
            continue
        for o in range(s + 20, min(s + 160, e - 12)):
            n = _u64(d, o)
            if n > 4 and _u32(d, o + 8) == n - 4 and o + 8 + n <= e and n > (e - s) // 2:
                found.append((o, o + 8 + n))
                break
    return found

def embedded_items(d):
    """Items nested inside a frame's data (plug-in states), not part of the tree: (start, end).
    Paths in there belong to the plug-in and aren't touched."""
    tree = {s for s, e in size_fields(d)}
    spans = []
    for m in re.finditer(b"hsin", d):
        o = m.start() - 12
        if o > 0 and o not in tree:
            size = _u64(d, o)
            if 48 <= size <= len(d) - o and d[o + 48:o + 52] == b"DSIN":
                spans.append((o, o + size))
    return spans

MAX_STR = 254  # one length byte (checked up to 142 in a file Maschine saved); longer is left alone

def _string_at(d, start, end):
    """If d[start:end] is a whole Maschine string (0x01, length byte, bytes): its prefix length."""
    n = end - start
    return 2 if n <= MAX_STR and d[start - 2:start] == bytes([1, n]) else 0

def _next_string(d, o, limit=6):
    """A string starting within `limit` zero bytes after o: (start, end, text) or None."""
    for skip in range(limit + 1):
        p = o + skip
        if p + 2 > len(d) or (skip and d[p - 1] != 0):
            return None
        if d[p] == 1 and 0 < d[p + 1] <= MAX_STR and p + 2 + d[p + 1] <= len(d):
            q, n = p + 2, d[p + 1]
            raw = d[q:q + n]
            if all(c >= 0x20 for c in raw):
                try:
                    return q, q + n, raw.decode("utf-8")
                except UnicodeDecodeError:
                    return None
    return None

class Ref:
    """One sample reference: absolute path, or relative path + root (+ library alias)."""
    def __init__(self, rel, root=None, alias=None):
        self.rel, self.root, self.alias = rel, root, alias       # each (start, end, text) or None

    @property
    def path(self):
        if self.root is None:
            return self.rel[2]
        return self.root[2].rstrip("/") + "/" + self.rel[2]

def sample_refs(d):
    """Every sample path in the project's own data (not inside plug-in states)."""
    inner = embedded_items(d)
    refs = []
    ext = b"|".join(re.escape(e.encode()) for e in AUDIO)
    for m in re.finditer(rb"(?:" + ext + rb")(?=[\x00-\x1f])", d, re.I):
        end = m.end()
        start = None
        for n in range(len(m.group()) + 1, min(end, MAX_STR + 1)):
            if d[end - n] < 0x20:
                break
            if _string_at(d, end - n, end):
                start = end - n
        if start is None or any(a <= start < b for a, b in inner):
            continue
        try:
            text = d[start:end].decode("utf-8")
        except UnicodeDecodeError:
            continue
        rel = (start, end, text)
        if text.startswith("/"):
            refs.append(Ref(rel))
            continue
        root = _next_string(d, end)
        if not root or not root[2].startswith("/"):
            continue
        alias = _next_string(d, root[1], 0)
        refs.append(Ref(rel, root, alias if alias and not alias[2].startswith("/") else None))
    return refs

def patch(d, changes):
    """changes: {(start, end): new text}. Replaces those strings and grows or shrinks every item and
    frame around them. Returns the new bytes, checked to parse the same way as the original."""
    sizes = size_fields(d)
    archives = archive_lengths(d)
    edits = []
    for (start, end), text in changes.items():
        pre = _string_at(d, start, end)
        raw = text.encode("utf-8")
        if not pre or len(raw) > MAX_STR:
            raise BadFile("path too long for Maschine: %r" % text)
        edits.append((start - pre, end, bytes([1, len(raw)]) + raw))
    edits.sort()
    buf = bytearray(d)
    for a, b, new in reversed(edits):
        delta = len(new) - (b - a)
        buf[a:b] = new
        for s, e in sizes:
            if s < a and b <= e:
                struct.pack_into("<Q", buf, s, _u64(buf, s) + delta)
        inside = [o for o, e in archives if o + 12 <= a and b <= e]
        if not inside:
            raise BadFile("path outside the project archive")
        for o in inside:
            struct.pack_into("<Q", buf, o, _u64(buf, o) + delta)
            struct.pack_into("<I", buf, o + 8, _u32(buf, o + 8) + delta)
    new = bytes(buf)
    if len(size_fields(new)) != len(sizes) or len(archive_lengths(new)) != len(archives):
        raise BadFile("structure changed")
    return new

# ---------------------------------------------------------------- finding the files
def _parts(p):
    return [x for x in p.lower().split("/") if x]

def common_tail(a, b):
    """How many trailing folders/file name two paths share (ignoring case)."""
    a, b = _parts(a), _parts(b)
    n = 0
    while n < min(len(a), len(b)) and a[-1 - n] == b[-1 - n]:
        n += 1
    return n

def guesses(ref, content_paths):
    """Likely new places of a missing sample, cheapest first."""
    path = ref.path
    g = []
    if ref.alias and ref.root is not None:
        for alias, root in content_paths:
            if alias.lower() == ref.alias[2].lower():
                g.append(root.rstrip("/") + "/" + ref.rel[2])
    i = path.find("/Native Instruments/")
    if i >= 0:
        tail = path[i + 1:]
        g += [SD + "/" + tail, "/ni/content/" + tail]
    m = re.match(r"/Volumes/[^/]+/(.+)", path)
    if m:
        g.append(SD + "/" + m.group(1))
    return [x for x in dict.fromkeys(g) if x != path]

def choose(missing, candidates):
    """The best candidate path for a missing one, or (None, number of equally good ones)."""
    good = [c for c in candidates if not any(a in c.lower() for a in AVOID)] or candidates
    if not good:
        return None, 0
    best = max(common_tail(missing, c) for c in good)
    top = sorted(c for c in good if common_tail(missing, c) == best)
    return (top[0], 1) if len(top) == 1 else (None, len(top))

def new_strings(ref, found):
    """{(start, end): text} that makes ref point to `found`."""
    rel_start, rel_end, rel = ref.rel
    if ref.root is None:
        return {(rel_start, rel_end): found}
    if found.lower().endswith("/" + rel.lower()):
        new_rel = found[len(found) - len(rel):]
    else:  # keep as many folders relative as before
        k = len([x for x in rel.split("/") if x])
        new_rel = "/".join(found.split("/")[-k:])
    new_root = found[:len(found) - len(new_rel) - 1] or "/"
    changes = {}
    if new_rel != rel:
        changes[(rel_start, rel_end)] = new_rel
    if new_root != ref.root[2]:
        changes[ref.root[:2]] = new_root
    return changes

# ---------------------------------------------------------------- main
def main():
    args = sys.argv[1:]
    apply = "--apply" in args
    only = args[args.index("--project") + 1] if "--project" in args else None
    dev = Device()
    mcp = maschine_mcp()
    if "--open" in args:  # just the project open on the Maschine
        if not mcp:
            out("ERROR", "Maschine's remote control (MCP) doesn't answer.")
            return 1
        only = mcp.call("get_project").get("file")
        if not only:
            out("ERROR", "The open project was never saved, so it has no samples to relink.")
            return 1
        if not any(only.startswith(d + "/") for d in PROJECT_DIRS):
            PROJECT_DIRS.append(os.path.dirname(only))
    out("STEP", "reading the project" if only else "reading the projects")
    listing = dev.lines("for D in %s; do [ -d \"$D\" ] && for F in \"$D\"/*.mxprj; do [ -f \"$F\" ] && "
                        "echo \"$(stat -c '%%s %%Y' \"$F\") $F\"; done; done; true"
                        % " ".join(shlex.quote(p) for p in PROJECT_DIRS))
    projects = {}
    for line in listing:
        size, mtime, path = line.split(" ", 2)
        name = os.path.basename(path)[:-6]
        if only is None or only in (name, path):
            projects[path] = (name, size + " " + mtime)
    if not projects:
        out("ERROR", "No project %s on the Maschine." % only if only else "No projects on the Maschine.")
        return 1

    tmp = tempfile.mkdtemp(prefix="maschine-relink-")
    files = {}
    for d in sorted({os.path.dirname(p) for p in projects}):
        names = [os.path.basename(p) for p in projects if os.path.dirname(p) == d]
        data = dev.run("cd %s && tar -cf - %s" % (shlex.quote(d), " ".join(shlex.quote(n) for n in names)))
        dest = os.path.join(tmp, str(len(files)))
        os.makedirs(dest)
        with tarfile.open(fileobj=io.BytesIO(data)) as t:
            t.extractall(dest)
        for n in names:
            files[d + "/" + n] = open(os.path.join(dest, n), "rb").read()

    refs = {}
    for path, data in files.items():
        try:
            size_fields(data)
            refs[path] = sample_refs(data)
        except (BadFile, struct.error) as e:
            out("WARN", "%s: can't read this project file (%s); skipped." % (projects[path][0], e))
    all_paths = sorted({r.path for rs in refs.values() for r in rs})
    present = dev.existing(all_paths)
    present_l = {p.lower() for p in present}
    missing = sorted({p for p in all_paths if p not in present and p.lower() not in present_l})
    if not missing:
        out("NOTHING", "No missing samples in %d project%s." % (len(refs), "" if len(refs) == 1 else "s"))
        return 0

    # where are they now?
    content = []
    if mcp:
        try:
            cp = mcp.call("get_content_paths")
            content = [(c["alias"], c["path"]) for c in cp.get("factory", []) + cp.get("user", [])]
        except Exception:
            pass
    by_ref = {}
    for rs in refs.values():
        for r in rs:
            if r.path in missing:
                by_ref.setdefault(r.path, r)
    guess = {p: guesses(r, content) for p, r in by_ref.items()}
    hit = dev.existing(sorted({g for gs in guess.values() for g in gs}))
    found, unsure = {}, {}
    try:  # the report just before --apply already searched: reuse what it found if it's still there
        cached = json.load(open(CACHE))
        cached = {p: f for p, f in cached.items() if p in missing}
    except (OSError, ValueError):
        cached = {}
    hit |= dev.existing(sorted(set(cached.values())))
    for p in missing:
        ok = [g for g in guess[p] + [cached.get(p)] if g in hit]
        if ok:
            found[p] = ok[0]
    rest = [p for p in missing if p not in found]
    if rest:
        out("STEP", "searching the Maschine for %d sample%s (takes a few minutes)" % (len(rest), "" if len(rest) == 1 else "s"))
        named = dev.find_by_name([os.path.basename(p) for p in rest])
        for p in rest:
            best, n = choose(p, named.get(os.path.basename(p).lower(), []))
            if best:
                found[p] = best
            else:
                unsure[p] = n

    try:
        os.makedirs(os.path.dirname(CACHE), exist_ok=True)
        json.dump(found, open(CACHE, "w"))
    except OSError:
        pass

    # per project
    open_proj = None
    if mcp:
        try:
            open_proj = mcp.call("get_project")
            # skipping Maschine's "Missing Sample" prompt leaves a partly loaded project marked
            # as changed; Maschine says not to save it, so it may be reopened without asking
            open_proj["partial"] = bool(open_proj.get("modified")) and bool(
                mcp.call("get_location_issues").get("has_location_issues"))
        except Exception:
            pass
    stamp = time.strftime("%Y-%m-%d %H%M%S")
    for path in sorted(refs, key=lambda p: projects[p][0].lower()):
        name = projects[path][0]
        miss = [r for r in refs[path] if r.path in missing]
        if not miss:
            continue
        changes = {}
        for r in miss:
            if r.path in found:
                changes.update(new_strings(r, found[r.path]))
        fixable = len({r.path for r in miss if r.path in found})
        out("PROJECT", name, len({r.path for r in miss}), fixable)
        for p in sorted({r.path for r in miss}):
            if p in found:
                out("FIX", name, p, found[p])
            elif unsure.get(p):
                out("AMBIGUOUS", name, p, unsure[p])
            else:
                out("NOTFOUND", name, p)
        is_open = bool(open_proj) and open_proj.get("file") == path
        if is_open and open_proj.get("partial") and changes:
            out("PARTIAL", name)
        if not apply or not changes:
            continue

        if is_open and open_proj.get("modified") and not open_proj.get("partial"):
            out("WARN", "%s is open on the Maschine with unsaved changes: save it there (or close it), "
                        "then fix again. Not changed." % name)
            continue
        try:
            new = patch(files[path], changes)
            after = {r.path for r in sample_refs(new)}
            want = {found[r.path] for r in miss if r.path in found}
            if not want <= after or len(sample_refs(new)) != len(refs[path]):
                raise BadFile("paths didn't come out as planned")
        except (BadFile, struct.error) as e:
            out("WARN", "%s: couldn't rewrite the project (%s). Not changed." % (name, e))
            continue
        # unchanged on the Maschine since we read it?
        now = dev.lines("stat -c '%%s %%Y' %s" % shlex.quote(path))
        if not now or now[0] != projects[path][1]:
            out("WARN", "%s changed on the Maschine while checking. Not changed; try again." % name)
            continue
        folder = os.path.join(BACKUPS, stamp)
        os.makedirs(folder, exist_ok=True)
        with open(os.path.join(folder, os.path.basename(path)), "wb") as f:
            f.write(files[path])
        tmpname = os.path.join(os.path.dirname(path), "." + os.path.basename(path) + ".relink")
        dev.run("cat > %s && sync && mv -f %s %s && sync" % (shlex.quote(tmpname), shlex.quote(tmpname),
                                                             shlex.quote(path)), new)
        out("FIXED", name, fixable)
        out("BACKUP", folder)
        if is_open:
            try:
                try:
                    mcp.call("load_project", path=path, discard_changes=True)
                except RuntimeError as e:
                    if "Missing Sample" not in str(e):  # the ones not found ask again: expected
                        raise
                issues = mcp.call("get_location_issues")
                out("RELOADED", name)
                if issues.get("has_location_issues"):
                    out("WARN", "%s still misses samples that aren't on the Maschine (in %s): skip them "
                                "there or locate them by hand." % (name, ", ".join(
                                    g.get("name", "?") for g in issues.get("groups", []))))
            except Exception as e:
                out("WARN", "Reopen %s on the Maschine to use the found samples (%s)." % (name, e))
        else:
            out("OPEN", name)
    return 0

if __name__ == "__main__":
    code = 1
    try:
        code = main()
    except Exception as e:
        out("ERROR", str(e))
    finally:
        out("END", code)  # File > EXPORT > SAMPLES waits for this line
    sys.exit(code)
