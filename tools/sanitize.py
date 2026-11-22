"""Replace the cluster's username, IP address and password with placeholders in every text file
under the given paths. Logs copied from the cluster contain absolute paths (/home/<user>/...).
Reads credentials.txt through remote.py and prints only file names and counts, never the values.

Usage: python sanitize.py <path> [<path> ...]      (exit code 1 if anything is left afterwards)
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import remote  # noqa: E402  (loads credentials internally)

SKIP_DIRS = {".git", "__pycache__"}
SKIP_FILES = {"known_hosts_cluster", "credentials.txt", "cluster.txt"}   # private, never committed
REPL = [(remote.PW, "<PASSWORD>"), (f"/home/{remote.USER}", "/home/<user>"),
        (f"{remote.USER}@", "<user>@"), (remote.IP, "<cluster-ip>")]


def files(paths):
    for root in paths:
        if os.path.isfile(root):
            yield root
            continue
        for d, dirs, names in os.walk(root):
            dirs[:] = [x for x in dirs if x not in SKIP_DIRS]
            for n in names:
                if n not in SKIP_FILES:
                    yield os.path.join(d, n)


changed = left = 0
for f in files(sys.argv[1:]):
    try:
        raw = open(f, "rb").read()
        text = raw.decode("utf-8")
    except (UnicodeDecodeError, OSError):
        continue
    new = text
    for secret, tag in REPL:
        if secret:
            new = new.replace(secret, tag)
    # any other home directory too (the cluster path to the work directory can change)
    new = re.sub(r"/home/(?!<user>)[^/\s\"']+/", "/home/<user>/", new)
    if new != text:
        open(f, "w", encoding="utf-8", newline="").write(new)
        changed += 1
    # anything still matching (e.g. the bare username in another context) is reported, not shown
    rest = sum(new.count(s) for s in (remote.PW, remote.USER, remote.IP) if s)
    if rest:
        left += 1
        print(f"still contains a credential value ({rest}x): {f}")
print(f"sanitized {changed} files; {left} files still need attention")
sys.exit(1 if left else 0)
