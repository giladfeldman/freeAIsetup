"""A `case` inside $( ) must write every pattern as (pattern): macOS's own bash 3.2 reads the ')' of a bare pattern as
the end of the $( ) and the script stops (real Mac, 2026-12-04: the Mac uninstaller died with "part: unbound
variable" and removed nothing; Linux tests run bash 5 and never saw it).
Also: no feature newer than bash 3.2 (associative arrays, ${x,,}, mapfile, &>>, |&, coproc, namerefs, [[ -v ]],
${x@Q}, wait -n, $EPOCHSECONDS) in any tracked .sh file (students run them with /bin/bash 3.2 on a Mac).
    python tests/bash32_case.py [--self-test]      ends RESULT pass=N fail=0
"""
import re
import subprocess
import sys


def subst_bodies(s):
    """Each $( ... ) (not $(( )): its start offset and text, matching parentheses and skipping quoted text."""
    i = 0
    while True:
        j = s.find("$(", i)
        if j < 0:
            return
        if s.startswith("$((", j):
            i = j + 3
            continue
        depth, k, q = 0, j + 1, None
        while k < len(s):
            c = s[k]
            if q:
                if c == "\\" and q == '"':
                    k += 1
                elif c == q:
                    q = None
            elif c in "'\"" and s[k - 1] != "\\":
                q = c
            elif c == "#" and s[k - 1] in " \t\n" and depth > 0:
                k = s.find("\n", k) - 1 if s.find("\n", k) > 0 else len(s)
            elif c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    break
            k += 1
        yield j, s[j:k + 1]
        i = j + 2


def bare_patterns(body):
    """Patterns of a case statement in this text that do not start with '('."""
    bad = []
    for m in re.finditer(r"\bcase\s+(\"[^\"]*\"|\S+)\s+in\b", body):
        rest = body[m.end():]
        first = rest.lstrip()
        if not first.startswith("(") and not first.startswith("esac"):
            bad.append(first[:40])
        for n in re.finditer(r";;&?|;&", rest):
            nxt = rest[n.end():].lstrip()
            if nxt.startswith("esac") or nxt.startswith("("):
                continue
            bad.append(nxt[:40])
    return bad


NEWER = re.compile(r"declare -A|local -A|\$\{[A-Za-z_]+(,,|\^\^|,|\^)\}|\bmapfile\b|\breadarray\b|&>>|\s\|&\s|\bcoproc\b"
                   r"|local -n|declare -n|\[\[ -v|\$\{[A-Za-z_]+@[QEPAa]\}|\bwait -n\b|\$EPOCHSECONDS|\$EPOCHREALTIME")


def newer(text):
    out = []
    for i, line in enumerate(text.split(chr(10))):
        m = NEWER.search(line)
        if m and not line.lstrip().startswith('#'):
            out.append((i + 1, m.group(0)))
    return out


LITERAL_NL = re.compile(r"\btr '" + chr(10) + "'")   # tr '<real line break>': a scripted edit's mangled backslash-n (2026-12-04)


def literal_nl(text):
    return [text.count(chr(10), 0, m.start()) + 1 for m in LITERAL_NL.finditer(text)]


def scan(text):
    out = []
    for j, body in subst_bodies(text):
        if re.search(r"\bcase\b", body):
            for b in bare_patterns(body):
                out.append((text.count("\n", 0, j) + 1, b))
    return out


def self_test():
    bad = 'x="$(while read -r l; do\n  case "$k" in a|b) echo hit; continue ;; esac\ndone)"\n'
    good = 'x="$(while read -r l; do\n  case "$k" in (a|b) echo hit; continue ;; (*) : ;; esac\ndone)"\n'
    plain = 'case "$k" in a|b) echo hit ;; esac\n'   # outside $( ): fine in bash 3.2
    second = 'y="$(case "$k" in (a) echo 1 ;; b) echo 2 ;; esac)"\n'
    ok = bool(scan(bad)) and not scan(good) and not scan(plain) and bool(scan(second))
    ok = ok and bool(newer('declare -A m')) and bool(newer('echo "${x,,}"')) and bool(newer('mapfile -t a < f'))
    ok = ok and not newer('# no ${x,,} here') and not newer("sed 's|a|&b|' f")
    ok = ok and bool(literal_nl("echo a | tr '" + chr(10) + "' ' '")) and not literal_nl(r"echo a | tr '\n' ' '")
    print(f"self-test: {'PASS' if ok else 'FAIL'}")
    return ok


def main():
    if "--self-test" in sys.argv:
        sys.exit(0 if self_test() else 1)
    files = subprocess.check_output(["git", "ls-files", "*.sh"], text=True).split()
    passed = failed = 0
    for f in files:
        text = open(f, encoding="utf-8", errors="replace").read()
        hits = scan(text)
        new = newer(text)
        for line, b in new:
            print(f"FAIL {f}:{line}: newer than bash 3.2: {b!r}")
        lit = literal_nl(text)
        for line in lit:
            print(f"FAIL {f}:{line}: a line break written literally inside tr's quotes (meant backslash-n)")
        for line, b in hits:
            print(f"FAIL {f}:{line}: case pattern without '(' inside $( ): {b!r}")
        if hits or new or lit:
            failed += 1
        else:
            passed += 1
    print(f"RESULT pass={passed} fail={failed}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
