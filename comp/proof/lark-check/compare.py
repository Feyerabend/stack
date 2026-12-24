"""Compare larkcheck with Lark's own checker (comp/dev/08/src/refine.py) on all .lark files in
the repository, except those in this project.

    python3 compare.py [-v]      -v prints every file

Writes nothing there. Exits with an error if larkcheck accepts something that Lark rejects,
or rejects something that Lark accepts, and the file is not listed in KNOWN.
"""
import hashlib, os, subprocess, sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
STACK = os.path.normpath(os.path.join(HERE, "../../.."))
PROJECT = os.path.dirname(HERE)
REFINE = os.path.join(STACK, "comp/dev/08/src/refine.py")
OURS = os.path.join(HERE, "../.lake/build/bin/larkcheck")

# File names, and why the verdicts differ.
KNOWN = {
    "06_affine_control.lark": "affine values are not checked",
    "01_affine.lark": "affine values are not checked",
    "02_nocopy.lark": "affine values are not checked",
    "16_affine_capture.lark": "affine values are not checked",
    "86_held_unsafe.lark": "affine values are not checked",
    "87_captured_unsafe.lark": "affine values are not checked",
    "88_patuse_unsafe.lark": "affine values are not checked",
    "89_copyimpl_unsafe.lark": "affine values are not checked",
    "03_missing_bound.lark": "Show requirements are not checked",
    "08_show_fn.lark": "Show requirements are not checked",
    "58_showvalue_unsafe.lark": "Show requirements are not checked",
    "59_ownshow_unsafe.lark": "Show requirements are not checked",
    "33_eqseam_fun.lark": "== on anything but integers gives no knowledge",
    "50_dataeq_safe.lark": "== on anything but integers gives no knowledge",
    "39_chosen_safe.lark": "a function that is chosen, or passes through a polymorphic function, may not have any requirement left",
    "52_ordering_safe.lark": "< on a type variable is not accepted, even if the function is only used on numbers and strings",
    "53_arith_safe.lark": "+ and - on a type variable are not accepted, even if the function is only used on numbers and strings",
    "79_compared_safe.lark": "a comparison that is saved in a let gives no knowledge when it is tested",
    "80_carried_safe.lark": "two equal calls count as different values, and a let in a condition gives no knowledge",
    "81_typed_safe.lark": "a function whose parameters have no type is outside, and its caller is rejected",
    "85_dup_safe.lark": "a function whose parameters have no type is outside, and its caller is rejected",
    "84_twocalls_safe.lark": "what a local function computes on the way gives no knowledge about the answer",
    "04_nonexhaustive.lark": "Lark 08 does not require a match to be exhaustive",
    "06_matchfail.lark": "Lark 08 does not require a match to be exhaustive",
    "10_nonexh_nested.lark": "Lark 08 does not require a match to be exhaustive",
    "11_nonexh_literal.lark": "Lark 08 does not require a match to be exhaustive",
}


def files():
    seen, out = set(), []
    for d, ds, fs in os.walk(STACK):
        ds[:] = sorted(x for x in ds if not x.startswith(".") and os.path.join(d, x) != PROJECT)
        for f in sorted(fs):
            if f.endswith(".lark"):
                p = os.path.join(d, f)
                h = hashlib.sha256(open(p, "rb").read()).digest()
                if h not in seen:
                    seen.add(h)
                    out.append(p)
    return out


def lark(f):
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    try:
        p = subprocess.run([sys.executable, REFINE, f], capture_output=True, text=True, timeout=60, env=env)
    except subprocess.TimeoutExpired:
        return "timed out"
    last = (p.stdout + p.stderr).strip().split("\n")[-1]
    for start, verdict in (("ok:", "accepted"), ("type error", "type error"), ("refinement error", "refuted")):
        if last.startswith(start):
            return verdict
    return "unproved" if last.endswith("unproved") else "cannot be read"


def larkcheck(fs):
    p = subprocess.run([OURS] + fs, capture_output=True, text=True, check=True)
    out, cur = {}, None
    for l in p.stdout.split("\n"):
        if l.startswith("  = "):
            out[cur] = l[4:].split(":")[0]
        elif l and not l.startswith(" "):
            cur = l
    return out


def main():
    fs = files()
    ours = larkcheck(fs)
    with ThreadPoolExecutor(6) as ex:
        theirs = dict(zip(fs, ex.map(lark, fs)))
    for (a, b), n in sorted(Counter((ours[f], theirs[f]) for f in fs).items()):
        print(f"{n:4}  larkcheck: {a:20} Lark: {b}")
    bad = 0
    for f in fs:
        a, b, name = ours[f], theirs[f], f[len(STACK) + 1:]
        if "-v" in sys.argv:
            print(f"{name}: {a} | {b}")
        if (a == "accepted as a whole") != (b == "accepted") and a in ("accepted as a whole", "rejected") \
                and not (a == "rejected" and b != "accepted"):
            why = KNOWN.get(os.path.basename(f))
            bad += why is None
            print(f"{'differs' if why else 'UNEXPECTED'}: {name}: {a} | {b}" + (f" ({why})" if why else ""))
    return bad > 0


sys.exit(main())
