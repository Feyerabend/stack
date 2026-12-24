"""
The compiled path does what the interpreter does.

Every program here is run by cek.py and its twin in C, cek.c, and then lowered and run
by tac_vm.py, by riscv_vm.py, and as C, both unoptimized and at -O3. All must print the line
written next to it, or all stop. The programs are about:

    calls — functions are curried in the source, but lower.py gives a function
            all its parameters at once, so a call may have fewer or more
            arguments than that, and a trait method must choose its impl. If it
            has none, a function may still mention it, as long as nothing calls
            that function. A builtin or a constructor may be a value too, like
            any other function;
    names — a name in TAC has no scope, so a local name may not be taken for a
            function, a method, a top-level let, a builtin, or a name that
            lower.py made up;
    types — a word does not say what type it has, so lower.py goes by the types:
            strings and data are compared by what is in them, a Float has a
            minus of its own, show writes each type its own way, and a function
            that compares, computes with or shows values of any type is copied
            for each one. So is one with a method that has an impl for a type
            without a tag, such as Int or a tuple. A type may be nested to any
            depth. One that holds itself at an ever larger type cannot be compared
            in a compiled program: lower.py says so, and cek.py answers;
    floats — have 32 bits, and one that is too big for that is `inf`,
            which float_to_int stops at, as it does at `nan` and at a number
            that an Int of 32 bits cannot hold;
    zero  — dividing by it stops the program, whatever the target would do;
    lets  — a top-level let may call a function that reads the lets before it;
    closures — opt.py removes a closure that is only called where it is made,
            but one in a top-level let is called from anywhere;
    constants — opt.py computes with them ahead of time, and must get what the C
            would, with its 64 bits. RISC-V and cek.c have 32, so they do not run these;
    imports — a module may use what it imports, and be imported by many.

The C needs a C compiler, `cc`. Without one those runs are left out, and it says so.

    python3 08/tests/compiled.py       # or: make -C 08 compiled
"""

from __future__ import annotations
import pathlib, re, shutil, signal, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

SRC      = pathlib.Path(__file__).resolve().parent.parent / "src"
MACHINES = ("cek.py", "tac_vm.py", "riscv_vm.py")
C_LEVELS = ("-O0", "-O3")

STOPS = None    # what a program wants if no machine may give an answer
BY_ZERO = "stopped: division by zero"    # the same, but only for that reason
NO_INT  = "stopped: float_to_int: not a finite number"    # and for this one
TOO_BIG = "stopped: float_to_int: too big for an Int"    # or this

# More than 32 bits can hold.
BIG  = "1" + "0" * 50 + ".0"
HUGE = f"let huge = {BIG}\nfn big(x : Float) : Float = x * 100000000000000000000.0\n"

OKS = """
type Foo = | Ok of Int
impl Show for Foo = { fn show(f) = "foo" }
impl Show for Result = { fn show(r) = "res" }
"""

MIX = """
trait Mix a = {
  fn mix : a -> Int -> Int
}

type Box = | Box of Int
type Cup = | Cup of Int | Empty

impl Copy for Box = {}

impl Mix for Box = {
  fn mix(b, k) = match b with | Box(n) => n * 10 + k end
}

impl Mix for Cup = {
  fn mix(c, k) = match c with | Cup(n) => n - k | Empty => k end
}
"""

# An impl may name fewer parameters than another, and return a function.
UNEVEN = """
trait Mix a = {
  fn mix : a -> Int -> Int
}

type Box = | Box of Int
type Cup = | Cup of Int

impl Copy for Cup = {}

impl Mix for Box = {
  fn mix(b) = match b with | Box(n) => fn(k) => n + k end
}

impl Mix for Cup = {
  fn mix(c, k) = match c with | Cup(n) => n * k end
}
"""

FOUR = """
trait Pick a = {
  fn pick : a -> String -> Bool -> a -> String
}

type Box = | Box of String

impl Copy for Box = {}

impl Pick for Box = {
  fn pick(b, s, q, c) =
    match b with | Box(t) => match c with | Box(u) => if q then t + s + u else u end end
}
"""

OPT = """
type Opt a = | None | Some of a
type L a = | Nil | Cons of a, L(a)
fn b(x : Bool) : String = if x then "y" else "n"
fn same(x, y) = x == y
fn both(x, y) = same(Some(x), Some(y))
fn elem(x, xs) = match xs with | Nil => False | Cons(y, r) => if x == y then True else elem(x, r) end
"""

SIZE = """
trait Size a = {
  fn size : a -> Int
}

type Box = | Box of Int

impl Size for Box = {
  fn size(b) = match b with | Box(n) => n end
}
"""

BY_TYPE = """
trait Mix a = {
  fn mix : a -> Int -> Int
}

type Box = | Box of Int
type Opt a = | None | Some of a

impl Copy for Box = {}
impl Copy for Opt = {}

impl Mix for Int = { fn mix(n, k) = n * 10 + k }
impl Mix for Float = { fn mix(x, k) = float_to_int(x) - k }
impl Mix for Bool = { fn mix(b, k) = if b then k else 0 - k }
impl Mix for String = { fn mix(s, k) = string_length(s) * k }
impl Mix for () = { fn mix(u, k) = k + 1 }
impl Mix for (Int, Int) = {
  fn mix(p, k) = match p with | (x, y) => mix(x, k) * 100 + mix(y, k) end
}
impl Mix for Box = { fn mix(b, k) = match b with | Box(n) => mix(n, k + 1) end }
impl Mix for Opt(a) = { fn mix(o, k) = match o with | None => 0 | Some(x) => k end }
impl Mix for Result(a, b) = {
  fn mix(r, k) = match r with | Ok(x) => k | Err(e) => 0 - k end
}

fn twice(x, k) = mix(x, mix(x, k))
fn ap(f, x, k) = f(x)(k)
"""

INC   = "fn inc(x : Int) : Int = x + 1\n"
TEN   = "fn(y) => y * 10"
THREE = "fn three(a : Int, b : Int, c : Int) : Int = a * 100 + b * 10 + c\n"
ADDER = "fn adder(a : Int) = fn(b) => a + b\n"

# name -> (declarations, the Int or String that main prints, what it prints)
# Methods that nobody has an impl of.
BARE = """
trait Bare a = {
  fn size : a -> Int
  fn grow : a -> Int -> Int
  fn many : a -> List(a)
}
"""

# A type that holds itself at a larger type, and a function that makes values of it.
NEST = OPT + """
type Nest a = | Flat of a | Deep of Nest(L(a))
fn nest(n : Int, x : a) : Nest(a) =
  if n == 0 then Flat(x) else Deep(nest(n - 1, Cons(x, Nil)))
"""


def lists(depth: int, inside: str) -> str:
    """A list in a list in a list, so deep."""
    return "Cons(" * depth + inside + ", Nil)" * depth


PROGRAMS: dict[str, tuple[str, str, str]] = {
    "method, two parameters":  (MIX, "int_to_string(mix(Box(3), 4) + mix(Cup(9), 1) "
                                     "+ mix(Empty, 100))", "142"),
    "method, one given":       (MIX, "let f = mix(Box(3)) in int_to_string(f(4) + f(5))", "69"),
    "method, bound":           (MIX, "let g = mix in int_to_string(g(Box(3), 4))", "34"),
    "method, passed":          (MIX + "fn ap(f, x, y) = f(x, y)\n",
                                "int_to_string(ap(mix, Box(3), 4) + ap(mix, Cup(3), 4))", "33"),
    "method, top-level let":   (MIX + "let m = mix\n", "int_to_string(m(Box(3), 4))", "34"),
    "method, polymorphic use": (MIX + "fn twice(x, k) = mix(x, mix(x, k))\n",
                                "int_to_string(twice(Box(1), 2))", "22"),
    "method, uneven impls":    (UNEVEN, "let f = mix(Cup(5)) in int_to_string("
                                        "mix(Box(3), 4) * 100 + mix(Cup(3), 4) + f(2))", "722"),
    "method, four parameters": (FOUR, 'let f = pick(Box("a"), "b") in '
                                      'f(True, Box("c")) + pick(Box("a"), "b", False)(Box("d"))',
                                "abcd"),
    "method, one parameter":   (SIZE + "let m = size\nfn ap(f, x) = f(x)\n",
                                "int_to_string(m(Box(3)) + ap(size, Box(4)) + size(Box(1)))", "8"),
    "function, some given":    (THREE, "let f = three(1) in let g = f(2) in "
                                       "int_to_string(g(3) + f(0, 1))", "224"),
    "function, passed":        (THREE + "fn ap(f, x) = f(x)\n",
                                "int_to_string(ap(three(4, 5), 6))", "456"),
    "function, one too many":  (ADDER, "int_to_string(adder(3, 4))", "7"),
    "function, one at a time": (ADDER, "int_to_string(adder(3)(4))", "7"),

    "parameter, a function's":  (INC + "fn g(inc, x) = inc(x)\n",
                                 f"int_to_string(g({TEN}, 3) + inc(1))", "32"),
    "parameter, captured":      (INC + "fn g(inc) = fn(x) => inc + x\n",
                                 "int_to_string(g(10)(3))", "13"),
    "let, a function's":        (INC, f"let inc = {TEN} in int_to_string(inc(3))", "30"),
    "pattern, a function's":    (INC + "type Wrap = | Wrap of (Int -> Int)\n",
                                 f"match Wrap({TEN}) with | Wrap(inc) => "
                                 "int_to_string(inc(3)) end", "30"),
    "parameter, a method's":    (SIZE + "fn g(size, b) = size(b)\n",
                                 "int_to_string(size(Box(3)) * 100 + g(fn(q) => 1, Box(3)))",
                                 "301"),
    "parameter, a let's":       ("let k = 5\nfn g(k : Int) : Int = k + 1\n",
                                 "int_to_string(g(30) + k)", "36"),
    "let, a let's, captured":   ("let k = 5\nlet h = (let k = 30 in fn(x) => x + k)\n"
                                 "let j = fn(x) => x + k\n",
                                 "int_to_string(h(1) * 100 + j(1))", "3106"),
    "parameter, a builtin's":   ("fn g(int_abs, x) = fn(z) => int_abs(x + z)\n",
                                 f"int_to_string(g({TEN}, 3)(1))", "40"),
    "function, a builtin's":    ("fn int_abs(x : Int) : Int = x + 5\n",
                                 "int_to_string(int_abs(3))", "8"),
    "let, a builtin's":         ("let string_length = 5\n",
                                 "int_to_string(string_length + 1)", "6"),
    "names of the closure":     ("let env = 5\n",
                                 "int_to_string((fn(x) => env + x)(4) + (fn(env) => env)(1))",
                                 "10"),
    "names of the temporaries": ("let t0 = 5\nlet r1 = 6\n"
                                 "fn g(t0 : Int, t1 : Int) : Int =\n"
                                 "  let a = t0 + t1 in let b = a * 2 in "
                                 "(if b > 3 then b + t0 else 1) + t1\n",
                                 "let a = t0 + r1 in int_to_string(g(a, 2) * 2 + t0)", "83"),
    "names of the stub":        (MIX + "let x = 9\nlet x1 = 7\n",
                                 "int_to_string(mix(Box(3), 4) * 100 + x * 10 + x1)", "3497"),

    "strings, equal":           (OPT, 'b("a" + "b" == "ab") + b("a" + "b" != "ab") + '
                                      'b("ab" == "a" + "") + b("" == "" + "")', "ynny"),
    "strings, ordered":         (OPT, 'b("a" + "b" < "b") + b("ab" <= "a" + "b") + '
                                      'b("ab" > "a" + "") + b("a" >= "é") + b("" < "a")',
                                 "yyyny"),
    "strings, in a pattern":    ("fn f(s) = match s with | \"ab\" => 1 | \"\" => 2 | _ => 3 end\n",
                                 'int_to_string(f("a" + "b") * 100 + f("" + "") * 10 + f("a"))',
                                 "123"),
    "data":                     (OPT, 'b(Some(1) == Some(1)) + b(Some(1) == Some(2)) + '
                                      'b(Some(1) == None) + b(Some(1) != Some(2)) + '
                                      'b(Some(None) == Some(Some(3)))', "ynnyn"),
    "builtin lists": (
        "", 'show(Cons(1, Nil) == Cons(1, Nil)) + show(Cons(1, Nil) == Cons(2, Nil))'
            ' + show(Cons(1, Nil) != Nil) + show(Cons("a" + "b", Nil) == Cons("ab", Nil))',
        "truefalsetruetrue"),
    "builtin lists, inside others": (
        "type Tree = | Leaf | Node of Int, List(Tree)\n"
        "fn same(x : a, y : a) : Bool = x == y\n",
        'show(same(Ok(Cons(1, Nil)), Ok(Cons(1, Nil))))'
        ' + show(same(Cons(Cons(1, Nil), Nil), Cons(Cons(2, Nil), Nil)))'
        ' + show(Node(1, Cons(Leaf, Nil)) == Node(1, Cons(Leaf, Nil)))', "truefalsetrue"),
    "impl for a type without its arguments": (
        "type Box a = | Box of a\n"
        "impl Show for Box = { fn show(b) = match b with | Box(_) => \"box\" end }\n"
        "impl Show for List = {\n"
        "  fn show(xs) = match xs with | Nil => \".\" | Cons(_, r) => \"x\" + show(r) end\n}\n"
        "impl Show for Result = { fn show(r) = match r with | Ok(_) => \"ok\" | Err(_) => \"err\" end }\n",
        'show(Box(1)) + show(Cons("a", Cons("b", Nil))) + show(string_to_int("x")) + show(3)',
        "boxxx.err3"),
    "a list of its own": (
        "type List a = | Leaf | More of a, List(a)\n",
        "show(More(1, Leaf) == More(1, Leaf)) + show(More(1, Leaf) == Leaf)", STOPS),
    "a list of its own, and the builtin": (
        "type List a = | Leaf | More of a, List(a)\n",
        "match Cons(1, Nil) with | Leaf => \"l\" | More(_, _) => \"m\" end", STOPS),
    "a Result of its own": (
        "type Result a b = | Ok of b | Err of a\n",
        'match Ok("a") with | Ok(s) => s | Err(n) => show(n + 1) end', STOPS),
    "a Result of its own, and string_to_int": (
        "type Result a b = | Ok of b | Err of a\n",
        'match string_to_int("7") with | Ok(s) => s | Err(n) => show(n) end', STOPS),
    "a Result of its own, and its own string_to_int": (
        "type Result = | Ok of Int | Err of String\nfn string_to_int(s : String) : Result = Ok(4)\n",
        'match string_to_int("7") with | Ok(n) => show(n) | Err(s) => s end', STOPS),
    "a Bool of its own": (
        "type Bool = | Yes | No\n"
        "impl Show for Bool = { fn show(b) = match b with | Yes => \"y\" | No => \"n\" end }\n",
        "show(Yes) + show(No) + show(3)", STOPS),
    "a Bool of its own, and if": (
        "type Bool = | Yes | No\n", 'if Yes then "a" else "b"', STOPS),
    "a Bool of its own, and <": (
        "type Bool = | Yes | No\n", 'match 1 < 2 with | Yes => "a" | No => "b" end', STOPS),
    "a Bool of its own, and true": (
        "type Bool = | Yes | No\n", 'match true with | Yes => "a" | No => "b" end', STOPS),
    "a Bool of its own, and the builtin show": (
        "type Bool = | Yes | No\n", "show(Yes)", STOPS),
    "a True of its own": (
        "type Tri = | True | False | Maybe\n",
        'match True with | True => "a" | False => "b" | Maybe => "c" end', STOPS),
    "a True with a field": (
        "type Tri = | True of Int | Maybe\n",
        'match True(1) with | True(n) => show(n) | Maybe => "c" end', STOPS),
    "an Int of its own":    ("type Int = | Zero | Succ of Int\n", "show(Zero + 1)", STOPS),
    "a Float of its own":   ("type Float a = | F of a\n", '"x"', STOPS),
    "a String of its own":  ("type String = | Empty\n", '"a" + Empty', STOPS),
    "an IO of its own":     ("type IO = | Io\n", '"x"', STOPS),
    "constructors Int and String": (
        "type Token = | Int of Int | String of String\n",
        'match Int(3) with | Int(n) => show(n) | String(s) => s end', "3"),
    "two types with an Ok": (
        OKS, 'show(string_to_int("7")) + show(Ok(1)) + show(string_to_int("x"))', "resfoores"),
    "two types with an Ok, one impl": (
        "type Foo = | Ok of Int\nimpl Show for Result = { fn show(r) = \"res\" }\n",
        'show(string_to_float("7.5"))', "res"),
    "two types with an Ok, by a function": (
        OKS + "fn use(f : a -> String, x : a) : String = f(x)\n",
        'use(show, string_to_int("7")) + use(show, Ok(1))', "resfoo"),
    "two types with an Ok, in a box": (
        OKS + "type Box a = | Box of a\n",
        'match Box(string_to_int("7")) with | Box(r) => show(r) + show(Ok(1)) end', "resfoo"),
    "a constructor as a value": (
        "type Foo = | Foo of Int\nfn ap(f : Int -> Foo) : Foo = f(4)\n",
        "match ap(Foo) with | Foo(n) => show(n) end", "4"),
    "a constructor as a value, many fields": (
        "type P = | P of Int, String, Bool\n"
        "fn sh(p : P) : String = match p with | P(a, b, c) => show(a) + b + show(c) end\n"
        "fn three(f : Int -> String -> Bool -> P) : String = sh(f(4)(\"x\")(true))\n"
        "fn two(f : Bool -> P) : String = sh(f(true)) + sh(f(false))\n",
        'three(P) + two(P(7, "y")) + two(P(8)("z"))', "4xtrue7ytrue7yfalse8ztrue8zfalse"),
    "a constructor as a value, builtin": (
        "fn wrap(f : Int -> Result(Int, String)) : Result(Int, String) = f(4)\n"
        "fn fold(f : a -> b -> b, z : b, xs : List(a)) : b =\n"
        "  match xs with | Nil => z | Cons(h, t) => f(h, fold(f, z, t)) end\n"
        "fn sum(xs : List(Int)) : Int = match xs with | Nil => 0 | Cons(h, t) => h + sum(t) end\n",
        'show(sum(fold(Cons, Nil, Cons(1, Cons(2, Nil))))) + (if wrap(Ok) == Ok(4) then "y" else "n")',
        "3y"),
    "a constructor as a value, in a top-level let": (
        "type Foo = | Foo of Int\nlet mk = Foo\nlet five = Cons(5)\n",
        "match (mk(3), five(Nil)) with | (Foo(n), Cons(h, t)) => show(n + h) | (f, Nil) => \"\" end",
        "8"),
    "a constructor as a value, of a function": (
        "type W = | W of Int -> Int\n"
        "fn ap(f : (Int -> Int) -> W) : Int = match f(fn(x) => x + 1) with | W(g) => g(4) end\n",
        "show(ap(W))", "5"),
    "a constructor as a value, named True": (
        "type Tri = | True of Int | Maybe\n"
        "fn ap(f : Int -> Tri) : Int = match f(6) with | True(n) => n | Maybe => 0 end\n",
        "show(ap(True))", STOPS),
    "data, holding itself":     (OPT, 'b(Cons("a" + "b", Cons("c", Nil)) == Cons("ab", Cons("c", Nil)))'
                                      ' + b(Cons(1, Cons(2, Nil)) == Cons(1, Nil))', "yn"),
    "data, two parameters":     (OPT + "type P a b = | P of b, a\n",
                                 'b(P("a" + "b", 1.5) == P("ab", 1.5)) + b(P(1, "a") == P(1, "b"))',
                                 "yn"),
    "data, from a builtin":     (OPT, 'b(string_to_int("12") == Ok(12)) + '
                                      'b(string_to_int("x") == string_to_int("y"))', "yy"),
    "tuples":                   (OPT, 'b((1, "a" + "b") == (1, "ab")) + b((1, 2.5) == (1, 2.0)) + '
                                      'b(() == ())', "yny"),
    "floats, inside":           (OPT + "fn nan(u : Int) : Float = float_sqrt(0.0 - 1.0)\n",
                                 "b(0.0 == 0.0 * (0.0 - 1.0)) + b(Some(0.0) == Some(0.0 * (0.0 - 1.0)))"
                                 " + b(nan(0) == nan(0)) + b(let p = nan(0) in both(p, p))",
                                 "yynn"),
    "any type":                 (OPT, 'b(same("a" + "b", "ab")) + b(same(1, 2)) + b(same(1.5, 1.5)) + '
                                      'b(both("a" + "b", "ab")) + b(both(1, 2))', "ynyyn"),
    "any type, calling itself": (OPT, 'b(elem("a" + "b", Cons("b", Cons("ab", Nil)))) + '
                                      'b(elem(3, Cons(1, Nil)))', "yn"),
    "any type, let":            (OPT + "let s = same\n",
                                 'let t = fn(x, y) => s(x, y) in '
                                 'b(t("a" + "b", "ab")) + b(t(1, 2)) + b(s(1.5, 1.5))', "yny"),
    "any type, ordered, added": (OPT + "fn less(x, y) = x < y\nfn plus(x, y) = x + y\n",
                                 'b(less("a" + "b", "b")) + b(less(0.0 - 2.0, 0.0 - 1.0)) + '
                                 'plus("c", "d") + float_to_string(plus(1.5, 1.0))', "yycd2.5"),
    "any type, in an impl":     (OPT + "type Two a = | Two of a, a\nimpl Show for Two(a) = {\n"
                                 "  fn show(t) = match t with | Two(x, y) => b(x == y) end\n}\n",
                                 'show(Two("a" + "b", "ab")) + show(Two(1, 2)) + show(3)', "yn3"),
    "any type, shown":          ("type Coin = | Coin of Int\nimpl Copy for Coin = {}\n"
                                 "impl Show for Coin = { fn show(c) = match c with | Coin(n) => show(n) + \"kr\" end }\n"
                                 "impl Show for List = {\n"
                                 "  fn show(xs) = match xs with | Nil => \".\" | Cons(x, r) => show(x) + \",\" + show(r) end\n}\n"
                                 "fn twice(x) = show(x) + show(x)\nfn pair(x, y) = twice(x) + show(y)\n",
                                 'pair(Coin(5), 7) + pair(1.5, "s") + pair(True, Cons(Coin(1), Cons(Coin(2), Nil)))',
                                 "5kr5kr71.51.5struetrue1kr,2kr,."),
    "any type, shown, in a let": (OPT, 'let s = fn(x) => show(x) in s(1) + s("x") + s(2.5) + s(False)',
                                 "1x2.5false"),
    "deep":                     (OPT, f"b({lists(30, '1')} == {lists(30, '1')}) + "
                                      f"b({lists(30, '1')} == {lists(30, '2')})", "yn"),
    "deep, any type":           (OPT, f"""b(same({lists(30, '"a" + "b"')}, {lists(30, '"ab"')})) + """
                                      f"""b(same({lists(30, '"a"')}, {lists(30, '"b"')}))""", "yn"),
    "deep, a function":         (OPT + INC, f"b({lists(30, 'inc')} == {lists(30, 'inc')})", STOPS),
    "larger, not compared":     (NEST + "fn deep(t : Nest(a)) : Int = match t with | Flat(_) => 0 "
                                        "| Deep(_) => 1 end\n",
                                 "show(deep(nest(20, 1))) + show(deep(nest(0, 1)))", "10"),

    "functions":                (OPT + INC, "b(same(inc, inc))", STOPS),
    "functions, inside":        (OPT + INC, "b((1, inc) == (1, inc))", STOPS),
    "functions, not reached":   (OPT + INC, "b((1, inc) == (2, inc))", "n"),

    "minus, floats":            ("fn f(x : Float) : Float = -x\n",
                                 'float_to_string(-1.5) + " " + float_to_string(f(2.5)) + " " + '
                                 'float_to_string(f(-(0.25))) + " " + float_to_string(f(0.0))',
                                 "-1.5 -2.5 0.25 -0.0"),
    "minus, any type":          ("fn neg(x) = -x\nfn sub(x, y) = neg(y - x)\n",
                                 'float_to_string(neg(1.5)) + " " + int_to_string(neg(3)) + " " + '
                                 'float_to_string(sub(1.0, 0.5)) + " " + int_to_string(sub(1, 5))',
                                 "-1.5 -3 0.5 -4"),
    "minus, any type, let":     ("", "let n = fn(x) => -x in "
                                     "float_to_string(n(1.0) + int_to_float(n(1)))", "-2.0"),
    "floats, in a pattern":     ("fn f(x) = match x with | 0.0 => 1 | -1.5 => 2 | _ => 3 end\n",
                                 "int_to_string(f(-0.0) * 100 + f(-1.5) * 10 + f(1.5))", "123"),

    "floats, in a pattern, inside": (
        "type Box a = | Box of a\n"
        "fn f(x) = match x with | (Box(-0.0), _) => 1 | (_, 0.0) => 2 | _ => 3 end\n",
        "int_to_string(f((Box(0.0), 1.0)) * 100 + f((Box(1.0), -0.0)) * 10 + f((Box(1.0), 1.0)))",
        "123"),

    "floats, in a pattern, rounded": (
        "fn f(x) = match x with | 0.3 => 1 | _ => 2 end\n",
        "int_to_string(f(0.1 * 3.0) * 100 + f(0.6 / 2.0) * 10 + f(0.31))", "112"),
    "floats, to a whole number": (
        "", " + ".join(f"show({g}({x}))" for g in ("float_floor", "float_ceil")
                       for x in ("-0.0", "0.0", "-0.5", "0.5", "-1.5", "1.5", "-2.0")),
        "-0.00.0-1.00.0-2.01.0-2.0" "-0.00.0-0.01.0-1.02.0-2.0"),
    "floats, too big":  (HUGE, 'show(big(big(1.0))) + show(-big(big(1.0))) + show(big(big(1.0)) + 1.0) + '
                               'show(1.0 / big(big(1.0))) + show(big(1.0))', "inf-infinf0.01e+20"),
    "floats, too big, written": (HUGE, 'show(huge) + show(-huge) + float_to_string(huge) + '
                                       'show(huge == big(big(1.0))) + show(huge > 1.0) + show(huge == -huge)',
                                 "inf-infinftruetruefalse"),
    "floats, too big, in a pattern": (
        HUGE + f"fn f(x) = match x with | {BIG} => 1 | _ => 2 end\n",
        "int_to_string(f(huge) * 100 + f(big(big(1.0))) * 10 + f(1.0))", "112"),
    "floats, too big, in a builtin": (
        HUGE, 'show(float_floor(huge)) + show(float_ceil(-huge)) + show(float_sqrt(huge)) + '
              'show(float_abs(-huge)) + " " + show(float_to_bits(huge)) + show(float_to_bits(-huge))',
        "inf-infinfinf 2139095040-8388608"),
    "floats, too big, from a string": (
        "", f'show(match string_to_float("{BIG}") with | Ok(f) => f | Err(e) => 0.0 end)', "inf"),

    "nan": ("fn nan(u : Int) : Float = float_sqrt(-1.0)\n",
            'show(nan(0)) + " " + show(0.0 / 0.0) + " " + float_to_string(nan(0) + 1.0) + " " + '
            'show(float_floor(nan(0)))', "nan nan nan nan"),
    "floats, to an Int": (
        "", 'show(float_to_int(2.9)) + " " + show(float_to_int(-2.9)) + " " + show(float_to_int(-0.0))', "2 -2 0"),
    "inf, to an Int":           (HUGE, "show(float_to_int(big(big(1.0))))", NO_INT),
    "inf, to an Int, written":  (HUGE, "show(float_to_int(huge))", NO_INT),
    "inf, to an Int, minus":    (HUGE, "show(float_to_int(-huge))", NO_INT),
    "inf, to an Int, unused":   (HUGE, 'let n = float_to_int(huge) in "on"', NO_INT),
    "inf, to an Int, handed over": (HUGE + "fn use(f, x) = f(x)\n", "show(use(float_to_int, huge))", NO_INT),
    "nan, to an Int":           ("", "show(float_to_int(float_sqrt(-1.0)))", NO_INT),
    "floats, to an Int, the last that fit": (
        "", 'show(float_to_int(2147483520.0)) + " " + show(float_to_int(-2147483648.0))', "2147483520 -2147483648"),
    "floats, to an Int, just too big":   ("", "show(float_to_int(2147483648.0))", TOO_BIG),
    "floats, to an Int, just too small": ("", "show(float_to_int(-2147483904.0))", TOO_BIG),
    "floats, to an Int, rounded up":     ("", "show(float_to_int(2147483647.0))", TOO_BIG),
    "floats, to an Int, far too big":    (HUGE, "show(float_to_int(big(1.0)))", TOO_BIG),
    "floats, to an Int, minus":          (HUGE, "show(float_to_int(-big(1.0)))", TOO_BIG),
    "floats, to an Int, too big, unused": (HUGE, 'let n = float_to_int(big(1.0)) in "on"', TOO_BIG),
    "floats, to an Int, too big, handed over": (
        HUGE + "fn use(f, x) = f(x)\n", "show(use(float_to_int, big(1.0)))", TOO_BIG),
    "floats, to an Int, too big, in a top-level let": (
        HUGE + "let n = float_to_int(big(1.0))\n", "show(n)", TOO_BIG),
    "floats, to an Int, too big, not reached": (
        HUGE + "fn f(x : Float) : Int = if x < 1000.0 then float_to_int(x) else 0\n",
        "show(f(big(1.0))) + show(f(7.5))", "07"),
    "nan, to an Int, not reached": (
        "fn f(x : Float) : Int = if x == x then float_to_int(x) else 0\n",
        "show(f(0.0 / 0.0)) + show(f(7.5))", "07"),

    "floats, as bits":  (
        "", 'show(float_to_bits(1.5)) + " " + show(float_to_bits(-1.5)) + " " + show(float_to_bits(-0.0))',
        "1069547520 -1077936128 -2147483648"),
    "floats, as bits, compared": (
        "fn neg(x : Float) : Bool = float_to_bits(x) < 0\n",
        'show(neg(-0.0)) + show(neg(0.0)) + show(float_to_bits(-1.5) / 65536) + '
        'show(float_to_bits(1.5) == float_to_bits(-1.5))', "truefalse-16448false"),

    "closure in a let":         ("let inc = fn(x) => x + 1\n",
                                 "int_to_string(inc(1) * 10 + inc(2))", "23"),
    "closure in a let, two":    ("let add = fn(x, y) => x + y\n",
                                 "let f = add(10) in int_to_string(f(1) + add(2, 3))", "16"),
    "closure in a let, copied": ("let inc = fn(x) => x + 1\nlet also = inc\n",
                                 "int_to_string(also(1) * 10 + inc(2))", "23"),
    "closure in a let, called": ("let inc = fn(x) => x + 1\nlet two = inc(1)\n",
                                 "int_to_string(two * 10 + inc(2))", "23"),
    "a let, by a function":     ("let k = 2 + 3\nfn f(x : Int) : Int = x + k\nlet m = f(1)\n",
                                 "int_to_string(m * 10 + k)", "65"),
    "a let, by a function, first and last": (
        "let base = 10\nfn a(n : Int) : Int = n + base\nlet one = a(1)\n"
        "fn b(n : Int) : Int = a(n) * one\nlet two = b(2)\n"
        "fn sum(n : Int) : Int = if n == 0 then base else two + sum(n - 1)\nlet three = sum(3)\n",
        'show(one) + " " + show(two) + " " + show(three)', "11 132 406"),
    "a let, by a closure":      ("let k = 7\nlet add = fn(x) => x + k\n"
                                 "fn use(f : Int -> Int) : Int = f(k)\nlet m = use(add)\n",
                                 "int_to_string(m)", "14"),
    "a let, by a method":       ("type Box = | Box of Int\nlet k = \"k\"\n"
                                 "impl Show for Box = { fn show(b) = k + \"!\" }\n"
                                 "let s = show(Box(1))\n", "s", "k!"),
    "closure in a let, holds":  ("fn adder(n : Int) = fn(x) => n + x\nlet k = 2 + 3\n"
                                 "let f = adder(k)\n", "int_to_string(f(1) * 10 + f(2))", "67"),
}

# A builtin that is handed over, kept, or given fewer arguments than it takes.
USE = "fn use(f, x) = f(x)\n"
SHOWN = USE + """
type T = | A | B of Int
type Q = | Q of Int

impl Show for T = {
  fn show(x) = match x with | A => "a" | B(n) => "b" + int_to_string(n) end
}

impl Show for Q = {
  fn show(x) = "q"
}
"""
OWN_SHOW = USE + "".join(
    f'impl Show for {t} = {{\n  fn show(x) = "my {t} "\n}}\n'
    for t in ("Int", "Float", "Bool", "String"))

PROGRAMS |= {
    "divide": ("fn d(a : Int, b : Int) : Int = a / b",
               'show(d(7, 2)) + " " + show(d(0 - 7, 2)) + " " + show(9 / 3)', "3 -3 3"),
    "divide by zero": ("fn d(a : Int, b : Int) : Int = a / b", "show(d(7, 0))", BY_ZERO),
    "divide by a literal zero": ("", "show(7 / 0)", BY_ZERO),
    "divide by zero, unused": ("", 'let x = 1 / 0 in "on"', BY_ZERO),
    "divide by zero, on top": ("let x : Int = 1 / 0", '"on"', BY_ZERO),
    "divide by zero, not reached": ("fn d(a : Int, b : Int) : Int = if b == 0 then 0 else a / b",
                                    'show(d(7, 0)) + " " + show(d(7, 2))', "0 3"),
    "divide by zero, after and": ("fn d(b : Int) : Bool = b != 0 and 6 / b == 1",
                                  "show(d(0))", BY_ZERO),
    "divide by zero, in a loop": (
        "fn go(n : Int, k : Int, acc : Int) : Int =\n"
        "  if n < 1 then acc else go(n - 1, k, acc + 12 / k)",
        'show(go(3, 5, 0)) + show(go(0, 0, 1)) + show(go(3, 0, 0))', BY_ZERO),
    "show, a string":            ("", 'show("hi")', "hi"),
    "show, handed over":         (USE, 'use(show, 42) + use(show, 1.5) + use(show, True) + use(show, "s")',
                                  "421.5trues"),
    "show, handed over, impl":   (SHOWN, "use(show, B(3)) + use(show, A) + use(show, Q(1)) + use(show, 5)",
                                  "b3aq5"),
    "show, impl for a word":     (OWN_SHOW, 'show(1) + use(show, 1.5) + show(True) + show(1.5) + use(show, "s")',
                                  "my Int my Float my Bool my Float my String "),
    "show, in a let":            ("", "let s = show in s(7) + s(1.5)", "71.5"),
    "show, in a top-level let":  ("let s = show\n", "s(7) + s(1.5)", "71.5"),
    "show, returned":            ("fn pick(u : Int) = show\n", "pick(0)(1.5) + pick(0)(2)", "1.52"),
    "show, at any type":         (USE + "fn s(x) = use(show, x)\n", "s(1) + s(1.5) + s(True)", "11.5true"),
    "show, in a constructor":    ("type F = | F of (Int -> String)\n",
                                  "match F(show) with | F(g) => g(9) end", "9"),
    "builtin, handed over":      (USE, 'use(int_to_string, use(string_length, "abc") + use(int_abs, -4))', "7"),
    "builtin, Float":            (USE, "float_to_string(use(float_sqrt, use(int_to_float, 9)))", "3.0"),
    "builtin, chosen by if":     ("", "(if 1 < 2 then int_to_string else show)(8)", "8"),
    "builtin, a Result":         (USE, 'match use(string_to_int, "12") with | Ok(n) => int_to_string(n) '
                                  '| Err(e) => "err" end', "12"),
    "builtin, one by one":       (USE, 'int_to_string(use(string_index, "abc")(1))', "98"),
    "builtin, some arguments":   ("", 'let f = string_slice("abcdef") in f(1)(3) + f(0, 1) + '
                                  'string_slice("abcdef", 1)(4)', "bcabcd"),
    "min and max":              ("", "show(min(3, 4)) + show(min(4, 3)) + show(max(3, 4)) + show(max(4, 3))",
                                  "3344"),
    "min and max, equal":       ("", "show(min(5, 5)) + show(max(5, 5))", "55"),
    "min and max, negative":    ("", 'show(min(-3, 2)) + " " + show(max(-3, 2)) + " " + show(max(-3, -7))',
                                  "-3 2 -3"),
    "min and max, nested":      ("fn clamp(lo : Int, hi : Int, x : Int) : Int = max(lo, min(hi, x))\n",
                                  "show(clamp(1, 9, 0)) + show(clamp(1, 9, 5)) + show(clamp(1, 9, 12))", "159"),
    "min and max, in a loop":   ("fn top(n : Int, m : Int) : Int = if n == 0 then m else "
                                  "top(n - 1, max(m, n * (10 - n)))\n", "show(top(9, 0))", "25"),
    "min, handed over":         ("fn fold(f, z, n) = if n == 0 then z else fold(f, f(z)(n - 4), n - 1)\n",
                                  'show(fold(min, 0, 6)) + " " + show(fold(max, 0, 6))', "-3 2"),
    "min, some arguments":      ("let floor = max(0)\n",
                                  "let f = min(7) in show(f(9)) + show(f(2)) + show(floor(-1)) + show(min(4)(6))",
                                  "7204"),
    "impl for Int":             (BY_TYPE, 'show(mix(3, 4)) + " " + show(twice(3, 4))', "34 64"),
    "impl for the built-in":    (BY_TYPE, 'show(twice(3.5, 4)) + " " + show(twice(1 < 2, 4)) + " " + '
                                 'show(twice("abc", 4)) + " " + show(twice((), 4))', "4 4 36 6"),
    "impl for a tuple":         (BY_TYPE, 'show(mix((1, 2), 4)) + " " + show(twice((1, 2), 4))',
                                 "1424 144844"),
    "impl for Int and Box":     (BY_TYPE, 'show(twice(Box(2), 4)) + " " + show(twice(Some(2), 4) + mix(None, 3))',
                                 "46 4"),
    "impl for Result":          (BY_TYPE, 'show(mix(string_to_int("7"), 3)) + show(mix(string_to_int("x"), 3))',
                                 "3-3"),
    "impl for Int, as value":   (BY_TYPE, 'show(ap(mix, 3, 4)) + " " + show(ap(mix, Box(3), 4)) + " " + '
                                 'show(ap(mix, "ab", 4))', "34 35 8"),
    "impl for Int, in a let":   (BY_TYPE + "let m = mix\nlet five = mix(5)\n",
                                 'let q = mix in show(m(2, 3) + m("ab", 3)) + " " + show(five(1)) + " " + '
                                 'show(q(2, 3) + q("ab", 3))', "29 51 29"),
    "impl for Int, name taken": (BY_TYPE + "fn g(mix : Int) : Int = mix + 1\n", "show(g(4))", "5"),
    "impl for Int, type open":  (BY_TYPE, "match None with | None => show(mix(1, 2)) | Some(x) => show(mix(x, 1)) end",
                                 "12"),
    "impl for a function":      ("trait Run a = {\n  fn run : a -> Int\n}\n"
                                 "impl Run for (Int -> Int) = { fn run(f) = f(3) }\n",
                                 "show(run(fn(x) => x + 1))", "4"),
    "impl Show for a tuple":    ("impl Show for (Int, String) = {\n"
                                 '  fn show(p) = match p with | (x, y) => "<" + show(x) + y + ">" end\n}\n'
                                 "fn use(f, x) = f(x)\n", 'use(show, (1, "a"))', "<1a>"),
    "min, chosen by if":        ("fn pick(b) = if b then min else max\n",
                                  "show(pick(1 < 2)(3, 8)) + show(pick(2 < 1)(3, 8))", "38"),
    "min, a function's name":   ("fn min(a : Int, b : Int) : Int = a * 10 + b\n",
                                  "show(min(3, 4)) + show(max(3, 4)) + show(min(1)(2))", "34412"),
    "min, a parameter's name":  ("fn g(min : Int, max : Int) : Int = min - max\n",
                                  "show(g(9, 2)) + show(min(9, 2))", "72"),
}

# Not for riscv_vm.py: these numbers do not fit in its words.
WIDE = {
    "wide, times":              ("", "int_to_string(100000 * 100001)", "10000100000"),
    "wide, plus and minus":     ("", 'int_to_string(2147483647 + 1) + " " + int_to_string(-2147483648 - 1)',
                                 "2147483648 -2147483649"),
    "wide, negated":            ("", "int_to_string(-(3000000000))", "-3000000000"),
    "wide, compared":           ("fn b(x : Bool) : String = if x then \"y\" else \"n\"\n",
                                 "b(4294967296 == 0) + b(4294967296 != 0) + b(2147483648 > 0) + "
                                 "b(2147483648 <= 0)", "nyyn"),
    "wide, min and max":        ("", 'show(min(4294967296, 1)) + " " + show(max(4294967296, 1))',
                                 "1 4294967296"),
}


# Files that the programs in IMPORTS import, and that import each other.
PROGRAMS |= {
    "no impl, called":   (BARE + "fn f(x) = size(x) + 1\nfn g(x) = f(x) * 2\n", "show(3)", "3"),
    "no impl, as a value": (
        BARE + "fn ap(f, x) = f(x)\nfn g(x) = let s = size in s(x) + ap(size, x) + ap(grow(x), 3)\n",
        "show(ap(fn (n) => n + 1, 3))", "4"),
    "no impl, in a closure": (
        BARE + "fn g(x, k) = let h = fn (y) => grow(x, y) + k in h(k)\n", '"on"', "on"),
    "no impl, compared": (
        BARE + "fn g(x) = many(x) == Cons(x, Nil)\nfn h(x) = if g(x) then size(x) else 0\n",
        '"on"', "on"),
    "no impl, taken apart": (
        BARE + "fn g(x) = match many(x) with | Cons(y, _) => show(size(y)) | Nil => \"\" end\n",
        '"on"', "on"),
    "no impl, beside one": (
        MIX + BARE + "fn g(x) = mix(x, 1) + size(x)\n", "show(mix(Box(3), 4))", "34"),
    "no impl, in another's impl": (
        BARE + "trait Total a = {\n  fn total : a -> Int\n}\n"
        "impl Total for Int = {\n  fn total(n) = n * 2\n}\n"
        "impl Total for List(a) = {\n  fn total(l) = match l with "
        "| Cons(x, _) => size(x) | Nil => 0 end\n}\n", "show(total(6))", "12"),
    "no impl, a local name": (
        BARE + "fn g(x) = size(x)\nfn f(size) = size + 1\n",
        "show(f(3) + (match Cons(5, Nil) with | Cons(grow, _) => grow | Nil => 0 end) "
        "+ (let many = 2 in many))", "11"),
    "no impl, and needed": (BARE + "fn f(x) = size(x)\n", "show(f(1))", STOPS),
}

MODULES = {
    "Weights": """
export trait Weight a = {
  fn weigh : a -> Int
}

export fn twice(x) = weigh(x) + weigh(x)

export fn next(n : Int) : Int = n + 1
""",
    "Boxes": """
export trait Size a = {
  fn size : a -> Int
}

export type Box = | Box of Int

impl Copy for Box = {}

impl Size for Box = {
  fn size(b) = match b with | Box(n) => n end
}

impl Show for Box = {
  fn show(b) = "[" + int_to_string(size(b)) + "]"
}

export let one : Box = Box(1)
export fn double(x : a) : Int = size(x) * 2
""",
    "Pairs": """
import Boxes

export type Pair = | Pair of Box, Int

impl Size for Pair = {
  fn size(p) = match p with | Pair(b, n) => size(b) + n end
}

export let first : Int = double(one)
export fn wrap(n : Int) : Box = Box(n)
export fn pair(n : Int) : Pair = Pair(wrap(n), first)
export fn write(b : Box) : String = show(b)
""",
    "Parity": """
import Boxes exposing (Box, size)

export fn even(b : Box) : Bool = if size(b) == 0 then True else odd(Box(size(b) - 1))
export fn odd(b : Box) : Bool = if size(b) == 0 then False else even(Box(size(b) - 1))
""",
    # These two, and the programs that import them, share the names of functions and lets.
    "Tens": """
let unit : Int = 10
fn step(n : Int) : Int = n + unit
fn min(a : Int, b : Int) : Int = a * 100 + b
export fn tens(n : Int) : Int = step(n)
export fn least(n : Int) : Int = min(n, 1)
fn main(io : IO) : IO = print(io, "Tens")
""",
    # These two import each other.
    "Ping": """
import Pong exposing (pong)
type Ball = | Ball of Int
export fn ping(n : Int) : Int = match Ball(n) with | Ball(m) => m + 1 end
""",
    "Pong": """
import Ping
type Net = | Net of Int
export fn pong(n : Int) : Int = match Net(n) with | Net(m) => m * 10 end
""",
    # These two use the builtin Result and List.
    "Reads": """
export fn number(s : String) : Int = match string_to_int(s) with | Ok(n) => n | Err(_) => 0 - 1 end
export fn half(n : Int) : Result(Int, String) = if n > 9 then Ok(n / 2) else Err("small")
""",
    "Lists": """
export fn upto(n : Int) : List(Int) = if n == 0 then Nil else Cons(n, upto(n - 1))
export fn total(xs : List(Int)) : Int = match xs with | Nil => 0 | Cons(x, r) => x + total(r) end
""",
    # And this one has a List of its own.
    "Snoc": """
type List a = | Nil | Cons of List(a), a
export fn last(n : Int) : Int = match Cons(Nil, n) with | Cons(_, x) => x | Nil => 0 end
""",
    # And this one a Bool.
    "Answers": """
export type Bool = | Yes | No
export fn yes(n : Int) : Bool = Yes
""",
    "Units": """
import Tens exposing (tens, step)

let unit : Int = 1
fn main(step : Int) : Int = let unit = step in unit * 7
export fn units(n : Int) : Int = min(step(n), 50) + unit
export fn local(n : Int) : Int = main(n) + (match (n, 2) with | (unit, step) => unit * step end)
""",
}

IMPORTS = {
    "import without an impl": (
        "import Weights\nfn more(x) = twice(x) + weigh(x)\n", "show(next(3))", "4"),
    "import, and give the impl": (
        "import Weights\ntype Box = | Box of Int\nimpl Copy for Box = {}\nimpl Weight for Box = {\n"
        "  fn weigh(b) = match b with | Box(n) => n end\n}\n", "show(twice(Box(4)))", "8"),
    "import of an import": ("import Pairs\n", "write(wrap(first + 3))", "[5]"),
    "import both, outer first": (
        "import Pairs\nimport Boxes\n", "int_to_string(double(pair(5)) + size(Box(1)))", "15"),
    "import both, inner first": (
        "import Boxes\nimport Pairs\n", "int_to_string(double(pair(5)) + size(Box(1)))", "15"),
    "import by two modules": (
        "import Pairs\nimport Parity\n", 'if even(wrap(4)) then "even" else "odd"', "even"),
    "import in two parts": (
        "import Pairs exposing (wrap)\nimport Boxes exposing (double)\n",
        "int_to_string(double(wrap(4)))", "8"),
    "import own impl of it": (
        "import Pairs\nimport Boxes\nimpl Size for Int = { fn size(n) = n }\n",
        "int_to_string(double(4) + size(pair(5)))", "15"),
    "import with a show": ("import Pairs\n", "show(wrap(3)) + show(4)", "[3]4"),
    "import not passed on": ("import Pairs\n", "int_to_string(double(wrap(4)))", STOPS),
    "import impl twice": (
        "import Pairs\nimport Boxes\nimpl Size for Box = { fn size(b) = 1 }\n",
        "int_to_string(size(wrap(4)))", STOPS),
    "import private names": (
        "import Tens exposing (tens)\nimport Units exposing (units)\n"
        "let unit : Int = 1000\nfn step(s : String) : String = s + show(unit)\n",
        'show(tens(1)) + " " + show(units(1)) + " " + step("s")', "11 12 s1000"),
    "import a name of its own": (
        "import Tens\nfn early(u : Int) : String = tens(\"a\")\n"
        "fn tens(s : String) : String = if s == \"aaa\" then s else tens(s + \"a\")\n",
        "early(0) + show(step(1))", "aaa11"),
    "import the last of two": (
        "import Tens exposing (step)\nimport Units exposing (unit)\n", "show(step(unit))", "11"),
    "import functions as values": (
        "import Tens\nimport Units\nfn step(n : Int) : Int = n * 2\n"
        "fn both(f : Int -> Int, g : Int -> Int, n : Int) : Int = f(g(n))\n",
        "show(both(step, tens, 1)) + show(both(tens, step, 1))", "2212"),
    "import local names": ("import Units\n", "show(local(3))", "27"),
    "import its own min": (
        "import Tens\n", 'show(least(7)) + " " + show(min(7, 1))', "701 1"),
    "import beside own min": (
        "import Units\nfn min(a : String, b : String) : String = b + a\n",
        'min("a", "b") + show(units(60))', "ba51"),
    "import in a ring": ("import Ping\nimport Pong\n", "show(ping(pong(2)))", "21"),
    "import beside own type": ("import Ping\ntype Ball = | Round\n", "show(ping(2))", STOPS),
    "import beside own constructor": (
        "import Ping\ntype Toy = | Ball of Int, Int\n", "show(ping(2))", STOPS),
    "import beside own Result": (
        "import Reads\nimport Lists\ntype Result x y = | Err of y | Ok of x\n"
        "type List a = | Cons of a, List(a) | Nil\n",
        'show(number("7")) + (match half(12) with | Ok(n) => show(n) | Err(s) => s end)'
        " + show(total(Cons(1, upto(3))))", "767"),
    "import beside another Result": (
        "import Reads\ntype Result a b = | Ok of b | Err of a\n", 'show(number("7"))', STOPS),
    "import beside an Ok as wide": (
        "import Reads\ntype Mark = | Bad | Ok of String\n",
        'show(number("7")) + (match Ok("a") with | Ok(s) => s | Bad => "b" end)', "7a"),
    "import beside an Ok, with impls": (
        "import Reads\ntype Mark = | Bad | Ok of String\n"
        "impl Show for Mark = { fn show(m) = \"mark\" }\n"
        "impl Show for Result = { fn show(r) = \"res\" }\n",
        'show(half(12)) + show(half(3)) + show(Ok("a")) + show(Bad)', "resresmarkmark"),
    "import beside a Cons, with impls": (
        "import Lists\ntype Chain = | End | Cons of Int, Int\n"
        "impl Show for Chain = { fn show(c) = \"chain\" }\n"
        "impl Show for List = { fn show(l) = \"list\" }\n",
        "show(upto(2)) + show(upto(0)) + show(Cons(1, 2))", "listlistchain"),
    "import beside a wider Ok": (
        "import Reads\ntype Mark = | Bad | Ok of Int, Int\n", "show(match half(12) with "
        "| Ok(n, m) => n + m | Bad => 0 end)", STOPS),
    "import beside a wider Ok, making none": (
        "import Reads\ntype Mark = | Bad | Ok of Int, Int\n", 'show(number("7"))', STOPS),
    "import beside another List": (
        "import Lists\ntype List a = | Leaf | More of a, List(a)\n",
        "show(total(upto(3)))", STOPS),
    "import another List": (
        "import Snoc\n", "show(last(4)) + (match Cons(1, Nil) with | Cons(x, _) => show(x) "
        '| Nil => "" end)', STOPS),
    "import another List, using none": ("import Snoc\n", "show(last(4))", STOPS),
    "import another Bool": (
        "import Answers\n", 'match yes(1) with | Yes => "a" | No => "b" end', STOPS),
    "import another Bool, and if": (
        "import Answers\n", 'if yes(1) then "a" else "b"', STOPS),
    "import two Lists, inner first": (
        "import Snoc\nimport Lists\n", "show(last(4) + total(upto(2)))", STOPS),
    "import two Lists, outer first": (
        "import Lists\nimport Snoc\n", "show(last(4) + total(upto(2)))", STOPS),
}


# Compared at an ever larger type: cek.py and cek.c answer, and lower.py says no.
LARGER = {
    "larger": (NEST, "b(nest(20, 1) == nest(20, 1)) + b(nest(20, 1) == nest(20, 2))", "yn"),
    "larger, any type": (NEST + "fn at(x, y) = same(nest(7, x), nest(7, y))\n",
                         'b(at(1, 1)) + b(at("a", "b"))', "yn"),
    "larger, in data": (OPT + "type N a = | End | More of a, N(Opt(a))\n",
                        "b(Some(More(1, More(Some(2), End))) == Some(More(1, More(Some(3), End))))",
                        "n"),
}
NO_COMPARE = "holds itself at an ever larger type"


def run(machine: str, path: pathlib.Path) -> str:
    return answer([sys.executable, str(SRC / machine), str(path)])


def run_c(level: str, path: pathlib.Path) -> str:
    exe = path.with_name(path.stem + level)
    c   = exe.with_name(exe.name + ".c")
    try:
        r = subprocess.run([sys.executable, str(SRC / "emit_tac_c.py"), str(path), level],
                           capture_output=True, text=True, timeout=60)
        if r.returncode != 0:
            return f"stopped: {(r.stderr.strip().splitlines() or [r.returncode])[-1]}"
        c.write_text(r.stdout)
        r = subprocess.run(["cc", "-w", "-o", str(exe), str(c), "-lm"],
                           capture_output=True, text=True, timeout=60)
    except subprocess.TimeoutExpired:
        return "not compiled in 60 s"
    if r.returncode != 0:
        return f"not C: {r.stderr.strip()}"
    return answer([str(exe)])


def build_cek_c(tmp: pathlib.Path) -> list[str]:
    """Compile cek.c once; each program is then linked to it."""
    objects = []
    for name in ("cek", "larkrun"):
        objects.append(str(tmp / f"{name}.o"))
        subprocess.run(["cc", "-w", "-O1", "-c", "-o", objects[-1], str(SRC / f"{name}.c")],
                       check=True)
    return objects


def run_cek_c(objects: list[str], path: pathlib.Path) -> str:
    exe = path.with_name(path.stem + "-cek")
    c   = exe.with_name(exe.name + ".c")
    try:
        r = subprocess.run([sys.executable, str(SRC / "emit_c_ast.py"), str(path)],
                           capture_output=True, text=True, timeout=60)
        if r.returncode != 0:
            return f"stopped: {(r.stderr.strip().splitlines() or [r.returncode])[-1]}"
        c.write_text(r.stdout)
        r = subprocess.run(["cc", "-w", f"-I{SRC}", "-o", str(exe), str(c), *objects],
                           capture_output=True, text=True, timeout=60)
    except subprocess.TimeoutExpired:
        return "not compiled in 60 s"
    if r.returncode != 0:
        return f"not C: {r.stderr.strip()}"
    return answer([str(exe)])


def answer(command: list[str]) -> str:
    try:
        r = subprocess.run(command, capture_output=True, text=True, timeout=60)
    except subprocess.TimeoutExpired:
        return "no answer in 60 s"
    if r.returncode < 0 and r.returncode != -signal.SIGABRT:   # abort() is how C stops
        return f"crashed: signal {-r.returncode}"
    if r.returncode != 0:
        lines = (r.stderr or r.stdout).strip().splitlines()
        return f"stopped: {lines[-1] if lines else r.returncode}"
    return r.stdout.rstrip("\n")


def main() -> int:
    ok = fail = 0
    levels = C_LEVELS if shutil.which("cc") else ()
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(4) as pool:
        for name, text in MODULES.items():
            (pathlib.Path(tmp) / f"{name.lower()}.lark").write_text(f"module {name}\n{text}")
        cek_c = build_cek_c(pathlib.Path(tmp)) if levels else []
        jobs = []
        for i, (name, (decls, text, want)) in enumerate((PROGRAMS | WIDE | IMPORTS | LARGER).items()):
            path = pathlib.Path(tmp) / f"p{i}.lark"
            path.write_text(f"module P{i}\n{decls}\nfn text(u : Int) : String =\n  {text}\n\n"
                            f"fn main(io : IO) : IO =\n  print(io, text(0))\n")
            for m in MACHINES:
                if name in WIDE and m == "riscv_vm.py":
                    continue
                jobs.append((name, m, want, pool.submit(run, m, path)))
            if cek_c and name not in WIDE:
                jobs.append((name, "cek.c", want, pool.submit(run_cek_c, cek_c, path)))
            for level in levels:
                jobs.append((name, f"C {level}", want, pool.submit(run_c, level, path)))
        for name, m, want, job in jobs:
            got = job.result()
            if name in LARGER and not m.startswith("cek"):
                want = NO_COMPARE
            if (got == want or want is STOPS and got.startswith("stopped: ")
                    or want in (BY_ZERO, NO_INT, TOO_BIG, NO_COMPARE)
                    and re.match("stopped: .*" + re.escape(want.removeprefix("stopped: ")) + "$", got)):
                ok += 1
            else:
                fail += 1
                print(f"  FAIL  {name:<26} {m:<12} want {want!r}, got {got!r}")
    print(f"  {ok} ok, {fail} fail")
    if not levels:
        print("  no `cc` here: the C was not run.")
    if fail == 0:
        print("  compiled path clean — every machine gives the same answers.")
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
