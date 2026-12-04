"""DeepSeek helper: what the agent may change, and copying its work back (.github/workflows/deepseek-helper.yml).

Run by the workflow (never by the agent), always with `python3 -I`.

  python3 -I copyback.py copy  <agent snapshot> <repo dir> <out dir> <main rev>
      Copies back ONLY regular UTF-8 .luau files the rules allow (no symlinks, no deletes, opened
      with O_NOFOLLOW), and the agent's message files from .deepseek/ into <out dir>.
  python3 -I copyback.py check <repo dir> <main rev>
      Reads NUL-separated staged paths on stdin and exits 1 if any is not allowed.

"Existing" means "on main": in <main rev> (the merge-base of the helper branch with main) OR in the
current origin/main, never "in the helper branch". A NEW shared module DeepSeek added on its own
branch stays editable there (review fixes); every module on main stays protected. Paths compare
case-insensitively (Windows clones would map `economyRules.luau` onto `EconomyRules.luau`).

Rules (paths relative to the repo root):
  - scripts/tests/<Name>.spec.luau            new or changed
  - src/StarterPlayerScripts/**.luau          new or changed (client code)
  - src/ReplicatedStorage/Shared/**.luau      NEW modules (not under Config/), or changes to the
                                              client-side presentation modules in SAFE_EXISTING.
    Existing shared rules are used by the server (validation, anti-cheat, economy): never changed.
"""
import os
import re
import stat
import subprocess
import sys

NAME = r"[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*"
SPEC = re.compile(r"scripts/tests/[A-Za-z0-9_-]+\.spec\.luau")
CLIENT = re.compile(r"src/StarterPlayerScripts/" + NAME + r"(?:\.client)?\.luau")
SHARED = re.compile(r"src/ReplicatedStorage/Shared/" + NAME + r"\.luau")
SAFE_EXISTING = {
    "src/ReplicatedStorage/Shared/" + n + ".luau"
    for n in (
        "AquariumBoids", "CreatureIdle", "CreatureLook", "DayNight", "EpicBlink", "Mood",
        "PhaserRhythm", "SfxLimiter", "SilhouettePlan", "SoundscapeRules",
        "Util/NumberFormat", "Util/Spring",
    )
}
MAX_FILE = 256 * 1024
MESSAGES = {"comment.md": 20000, "question.md": 8000, "pr-title.txt": 200, "pr-body.md": 20000, "ready": 0}


def allowed(rel: str, existed: bool) -> bool:
    if ".." in rel.split("/"):
        return False
    if SPEC.fullmatch(rel) or CLIENT.fullmatch(rel):
        return True
    if SHARED.fullmatch(rel):
        if rel.casefold().startswith("src/replicatedstorage/shared/config/"):
            return False
        return (not existed) or rel in SAFE_EXISTING
    return False


def read_regular(path: str, limit: int):
    """Read a regular file without following symlinks; None if it isn't one."""
    try:
        fd = os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
    except OSError:
        return None
    try:
        if not stat.S_ISREG(os.fstat(fd).st_mode):
            return None
        chunks, total = [], 0
        while total <= limit:
            b = os.read(fd, 65536)
            if not b:
                break
            chunks.append(b)
            total += len(b)
        return b"".join(chunks)
    finally:
        os.close(fd)


def is_text(data: bytes) -> bool:
    if b"\x00" in data:
        return False
    try:
        data.decode("utf-8")
    except UnicodeDecodeError:
        return False
    return True


def files_at(repo: str, rev: str) -> set:
    return set(subprocess.run(
        ["git", "-C", repo, "-c", "core.fsmonitor=false", "ls-tree", "-r", "--name-only", "-z", rev],
        check=True, capture_output=True).stdout.decode("utf-8", "surrogateescape").split("\0"))


def on_main(repo: str, main_rev: str) -> set:
    """Casefolded paths on main: the branch's merge-base plus the current origin/main."""
    paths = files_at(repo, main_rev) | files_at(repo, "refs/remotes/origin/main")
    return {p.casefold() for p in paths if p}


def copy(agent: str, repo: str, out: str, main_rev: str) -> None:
    agent, repo = os.path.realpath(agent), os.path.realpath(repo)
    main_files = on_main(repo, main_rev)
    copied, refused = [], []
    for dirpath, dirnames, filenames in os.walk(agent, followlinks=False):
        dirnames[:] = [d for d in dirnames if not os.path.islink(os.path.join(dirpath, d)) and d != ".deepseek"]
        for f in filenames:
            p = os.path.join(dirpath, f)
            rel = os.path.relpath(p, agent).replace(os.sep, "/")
            if not rel.endswith(".luau"):
                continue
            dest = os.path.join(repo, rel)
            old = read_regular(dest, MAX_FILE) if os.path.lexists(dest) else None
            data = read_regular(p, MAX_FILE)
            if data is None or data == old:
                continue
            if os.path.lexists(dest) and old is None:
                refused.append(rel)  # destination is a link or not a regular file
                continue
            if not allowed(rel, rel.casefold() in main_files) or len(data) > MAX_FILE or not is_text(data):
                refused.append(rel)
                continue
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            with open(dest, "wb") as fh:
                fh.write(data)
            copied.append(rel)
    os.makedirs(out, exist_ok=True)
    for name, cap in MESSAGES.items():
        data = read_regular(os.path.join(agent, ".deepseek", name), max(cap, 1))
        if data is None:
            continue
        if name == "ready":
            open(os.path.join(out, name), "wb").close()
        elif is_text(data):
            with open(os.path.join(out, name), "wb") as fh:
                fh.write(data[:cap])
    print("copied:", " ".join(copied) or "-")
    print("not copied (not allowed, binary, too large or not a regular file):", " ".join(refused) or "-")
    if refused:
        with open(os.path.join(out, "refused.txt"), "w", encoding="utf-8") as fh:
            fh.write("\n".join(refused))


def check(repo: str, main_rev: str) -> int:
    existing = on_main(repo, main_rev)
    bad = 0
    for rel in sys.stdin.buffer.read().decode("utf-8", "surrogateescape").split("\0"):
        if rel and not allowed(rel, rel.casefold() in existing):
            print("not allowed:", repr(rel))
            bad = 1
    return bad


if __name__ == "__main__":
    if sys.argv[1] == "copy":
        copy(*sys.argv[2:6])
    elif sys.argv[1] == "check":
        sys.exit(check(*sys.argv[2:4]))
    else:
        sys.exit("usage: copy <agent> <repo> <out> <main rev> | check <repo> <main rev>")
