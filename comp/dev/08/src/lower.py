"""
Lark lowerer — typed AST  →  TAC.

Entry point:
    lower(tprog: TProgram) -> TAC

Design
------
Every TExpr node is lowered by lower_expr(), which appends instructions to
the current Function and returns the Val (Tmp or Const) that holds the result.

Closures
--------
TLambda nodes are closure-converted inline:
  1. Compute the set of free variables (vars in body not bound by the lambda's
     own parameters or any enclosing let/match binding added since the
     enclosing function started).
  2. If there are no free variables: lift to a top-level function; emit
     IAllocClosure with an empty captured list (the runtime can optimise
     the env away).
  3. If there are free variables: lift to a top-level function with an
     extra leading `env` parameter; emit IAllocClosure with the free values.
     Inside the lifted function, each free variable is loaded with IGetField
     from env at the start.

The lifted function name is unique: <enclosing_fn>$lam<n>.

Pattern matching
----------------
Each match arm generates:
  • a tag-check / literal-check that jumps to the arm body or falls through
    to the next arm
  • binding of pattern variables via IGetField (for constructor fields)
  • the arm body, assigned to a shared destination temporary

Builtins
--------
print, show, read, and the conversion builtins are lowered as ICall nodes.
The callee names match what the runtime library exports.
"""

from __future__ import annotations
import re, sys, os
from contextlib import contextmanager
sys.path.insert(0, os.path.dirname(__file__))

from dataclasses import replace
from typing import Union
import ty

from typed_tree import (
    TProgram, TFnDecl, TLetDecl, TTypeDecl, TImplDecl,
    TExpr, TLit, TVar, TCon, TTupleExpr, TApply, TBinOp, TUnaryOp,
    TLetExpr, TIfExpr, TMatchExpr, TLambda,
    TPat, TPWild, TPVar, TPLit, TPCon, TPTuple,
)
from tac import (
    TAC, Function, Val, Tmp, Const,
    IAssign, IBinOp, IUnary, ICall, IClosureCall,
    IReturn, ILabel, IJump, ICondJump,
    IAlloc, IGetTag, IGetField, IAllocClosure,
)

# Names of builtin functions — lowered as direct ICall nodes.
_BUILTINS: frozenset[str] = frozenset({
    "print", "read", "read_all", "show",
    "int_to_float", "float_to_int", "int_to_string", "float_to_string",
    "__show_float", "__show_bool",
    "__float_add", "__float_sub", "__float_mul", "__float_div",
    "__float_lt", "__float_le", "__float_gt", "__float_ge",
    "__str_concat",
    # stdlib built-ins
    "string_length",
    "int_abs", "float_abs", "float_sqrt", "float_floor", "float_ceil",
    # No target has these two: _lower_apply makes a comparison of a call to them.
    "min", "max",
    # string-decomposition prims (self-host M0): scalar-returning ones lower to a
    # plain ICall + runtime stub; string_to_int/string_to_float return a Result
    # and are special-cased in _lower_apply (see _lower_string_to_result).
    "string_index", "string_slice", "char_to_string", "float_to_bits",
    "string_to_int", "string_to_float",
})


# -- Free-variable analysis --

def _free(expr: TExpr, bound: frozenset[str]) -> frozenset[str]:
    """Return the set of names used in expr that are not in bound."""
    match expr:
        case TVar(name=n):
            return frozenset({n}) - bound
        case TCon() | TLit():
            return frozenset()
        case TTupleExpr(elems=es):
            return frozenset().union(*(_free(e, bound) for e in es))
        case TApply(fn=f, args=args):
            return _free(f, bound) | frozenset().union(*(_free(a, bound) for a in args))
        case TBinOp(left=l, right=r):
            return _free(l, bound) | _free(r, bound)
        case TUnaryOp(operand=e):
            return _free(e, bound)
        case TLetExpr(name=n, value=v, body=b):
            return _free(v, bound) | _free(b, bound | {n})
        case TIfExpr(cond=c, then_=t, else_=e):
            return _free(c, bound) | _free(t, bound) | _free(e, bound)
        case TMatchExpr(scrutinee=s, arms=arms):
            fvs = _free(s, bound)
            for pat, body in arms:
                fvs |= _free(body, bound | _pat_bound(pat))
            return fvs
        case TLambda(params=params, body=b):
            inner_bound = bound | frozenset(n for n, _ in params)
            return _free(b, inner_bound)
        case _:
            return frozenset()

def _pat_bound(pat: TPat) -> frozenset[str]:
    match pat:
        case TPWild() | TPLit():    return frozenset()
        case TPVar(name=n):         return frozenset({n})
        case TPCon(args=subs):      return frozenset().union(*(_pat_bound(s) for s in subs))
        case TPTuple(elems=es):     return frozenset().union(*(_pat_bound(e) for e in es))
        case _:                     return frozenset()


# -- Names --

# The names Function.fresh() makes here: a hint and a number.
_FRESH = re.compile(r"(t|r|f|fn|eq|tag|tag_ok|fld|cap|clos)[0-9]+")


def _separate_names(tprog: TProgram) -> TProgram:
    """Rename what would be taken for something else further on.

    A name is only a string in TAC. The lowerer asks whether it is a global
    function, and the backends whether it is a builtin or a top-level let,
    without regard to scope. So a local name that is also one of those gets a
    `$l` added, and a top-level name that is also a builtin a `$u`. No name in
    the source has a `$` in it. `show` stays what it is as a trait method: it
    has its own way through _lower_apply.
    """
    own: set[str] = set()   # functions and lets
    methods: set[str] = set()
    for d in tprog.decls:
        if isinstance(d, (TFnDecl, TLetDecl)):
            own.add(d.name)
        elif isinstance(d, TImplDecl):
            methods.update(m.name for m in d.methods)
    methods.discard("show")
    top = {
        n: n + "$u" for n in own | methods
        if n in _BUILTINS or _FRESH.fullmatch(n) or n == "env"
    }
    taken = _BUILTINS | own | methods | {"env"}

    def bind(names, scope: dict[str, str]) -> dict[str, str]:
        return {**scope, **{
            n: n + "$l" if n in taken or _FRESH.fullmatch(n) else n for n in names
        }}

    def params(ps, scope: dict[str, str]):
        return tuple((scope[n], t) for n, t in ps)

    def pat(p: TPat, scope: dict[str, str]) -> TPat:
        match p:
            case TPVar(name=n):       return replace(p, name=scope[n])
            case TPCon(args=subs):    return replace(p, args=tuple(pat(s, scope) for s in subs))
            case TPTuple(elems=subs): return replace(p, elems=tuple(pat(s, scope) for s in subs))
            case _:                   return p

    def expr(e: TExpr, scope: dict[str, str]) -> TExpr:
        match e:
            case TVar(name=n):
                return replace(e, name=scope.get(n, n))
            case TTupleExpr(elems=es):
                return replace(e, elems=tuple(expr(x, scope) for x in es))
            case TApply(fn=f, args=args):
                return replace(e, fn=expr(f, scope), args=tuple(expr(a, scope) for a in args))
            case TBinOp(left=l, right=r):
                return replace(e, left=expr(l, scope), right=expr(r, scope))
            case TUnaryOp(operand=x):
                return replace(e, operand=expr(x, scope))
            case TLetExpr(name=n, value=v, body=b):
                inner = bind((n,), scope)
                return replace(e, name=inner[n], value=expr(v, scope), body=expr(b, inner))
            case TIfExpr(cond=c, then_=t, else_=f):
                return replace(e, cond=expr(c, scope), then_=expr(t, scope), else_=expr(f, scope))
            case TMatchExpr(scrutinee=s, arms=arms):
                new = []
                for p, b in arms:
                    inner = bind(_pat_bound(p), scope)
                    new.append((pat(p, inner), expr(b, inner)))
                return replace(e, scrutinee=expr(s, scope), arms=tuple(new))
            case TLambda(params=ps, body=b):
                inner = bind((n for n, _ in ps), scope)
                return replace(e, params=params(ps, inner), body=expr(b, inner))
            case _:
                return e

    def function(d: TFnDecl) -> TFnDecl:
        inner = bind((n for n, _ in d.params), top)
        return replace(d, name=top.get(d.name, d.name), params=params(d.params, inner),
                       body=expr(d.body, inner))

    def decl(d):
        match d:
            case TFnDecl():
                return function(d)
            case TLetDecl():
                return replace(d, name=top.get(d.name, d.name), value=expr(d.value, top))
            case TImplDecl(methods=ms):
                return replace(d, methods=tuple(function(m) for m in ms))
            case _:
                return d

    return replace(tprog, decls=tuple(decl(d) for d in tprog.decls))


# -- One type at a time --

# A function that calls itself at an ever larger type is copied for so many of
# them, and no more. The type it is first used at may be of any size.
_LARGER_COPIES = 11

# A type that holds itself at an ever larger type, as `type Nest a = | Flat of a
# | Deep of Nest(List(a))`, would need a function to compare it for each of them.
# After so many, a comparison of it is refused.
_LARGER_EQUALITIES = 5


class _Growth:
    """How many times the types met on the way down have become deeper."""
    def __init__(self) -> None:
        self.deepest = -1
        self.times   = -1       # the first type is not deeper than another

    @contextmanager
    def at(self, t: ty.Mono):
        """While in here, t is one of the types met. Gives the number of times."""
        before = self.deepest, self.times
        if _depth(t) > self.deepest:
            self.deepest = _depth(t)
            self.times  += 1
        try:
            yield self.times
        finally:
            self.deepest, self.times = before


def _depth(t: ty.Mono) -> int:
    match t:
        case ty.TApp(args=parts) | ty.TTup(elems=parts):
            return 1 + max(map(_depth, parts), default=0)
        case ty.TFn(param=p, result=r):
            return max(1 + _depth(p), _depth(r))
        case _:
            return 0


def _params(t: ty.Mono) -> tuple[ty.Mono, ...]:
    """The types of the arguments a function of type t takes, one after another."""
    params: list[ty.Mono] = []
    while isinstance(t, ty.TFn):
        params.append(t.param)
        t = t.result
    return tuple(params)


def _type_name(t: ty.Mono) -> str | None:
    """The name an impl for type t has in TImplDecl; None if t is not known. All
    tuples share one name, as do functions and IO: cek.py cannot tell them apart."""
    match t:
        case ty.TVar():                  return None
        case ty.TCon(name=n) if n != "IO": return n
        case ty.TApp(head=h):            return h
        case _:                          return "?"


def _at(t: ty.Mono, sub: ty.Subst) -> ty.Mono:
    """t with the variables sub has replaced, once: two definitions may number
    theirs alike."""
    match t:
        case ty.TVar(id=i):          return sub.get(i, t)
        case ty.TApp(head=h, args=ts): return ty.TApp(h, tuple(_at(u, sub) for u in ts))
        case ty.TFn(param=p, result=r): return ty.TFn(_at(p, sub), _at(r, sub))
        case ty.TTup(elems=ts):      return ty.TTup(tuple(_at(u, sub) for u in ts))
        case _:                      return t


def _match_type(general: ty.Mono, t: ty.Mono, sub: ty.Subst) -> None:
    """Put in sub what general's variables stand for when it is used as t."""
    match general, t:
        case ty.TVar(id=i), _:
            sub.setdefault(i, t)
        case ty.TApp(args=gs), ty.TApp(args=ts):
            for g, u in zip(gs, ts):
                _match_type(g, u, sub)
        case ty.TTup(elems=gs), ty.TTup(elems=ts):
            for g, u in zip(gs, ts):
                _match_type(g, u, sub)
        case ty.TFn(), ty.TFn():
            _match_type(general.param, t.param, sub)
            _match_type(general.result, t.result, sub)


def _inside(expr: TExpr):
    """expr and every expression in it."""
    todo: list = [expr]
    while todo:
        x = todo.pop()
        if isinstance(x, tuple):
            todo.extend(x)
        elif isinstance(x, TExpr):
            yield x
            todo.extend(vars(x).values())


class _Generic:
    """A definition to be copied once for each type it is used at."""
    def __init__(self, name: str, typ: ty.Mono, make) -> None:
        self.name   = name
        self.typ    = typ
        self._make  = make      # (name, substitution, is it one too many) -> copy
        self.growth = _Growth()
        self.copies: dict[ty.Mono, tuple[str, object]] = {}


def _one_type_each(tprog: TProgram) -> TProgram:
    """Copy the definitions that use an operator, or show, at a type their caller
    chooses.

    A word at run time does not say what type it has, so `x == y` is a different
    computation for an Int, a Float, a String and a list. Where x is of any type,
    as in `fn same(x, y) = x == y`, the definition is copied for each type it is
    used at, and so is what uses it in turn at a type chosen further out. The
    copies are called `same$1`, `same$2`, ... A method in an impl of that kind is
    called directly, as the type says which impl it is.

    So is every method with an impl for a type that has no constructors in the
    program, such as Int or a tuple: there is no tag to find that impl by.

    A method without any impl has nothing to call. What uses it stops there.
    """
    methods: dict[tuple[str, str], TFnDecl] = {}
    defs: dict[str, TFnDecl | TLetDecl] = {}
    for d in tprog.decls:
        if isinstance(d, (TFnDecl, TLetDecl)):
            defs[d.name] = d
        elif isinstance(d, TImplDecl):
            methods.update(((m.name, d.for_type), m) for m in d.methods)

    def depends(typ: ty.Mono, body: TExpr, sub: ty.Subst, generic) -> bool:
        """Does body do something that hangs on a variable in typ?  Yes, too,
        when it hangs on another variable: a copy more does no harm."""
        if not ty.free_vars(typ):
            return False
        return any(
            isinstance(e, TBinOp) and bool(ty.free_vars(_at(e.left.typ, sub)))
            or isinstance(e, TUnaryOp) and bool(ty.free_vars(_at(e.typ, sub)))
            or isinstance(e, TVar) and e.name == "show" and bool(ty.free_vars(_at(e.typ, sub)))
            or isinstance(e, TVar) and generic(e.name)
            for e in _inside(body))

    tagged = {d.name for d in tprog.decls if isinstance(d, TTypeDecl) and d.variants}
    # Methods that only the type can choose an impl of. The lowerer sees to show.
    by_type = {n for n, tn in methods if n != "show" and tn not in tagged}
    nowhere: set[str] = set()   # those of them used where the type is not known

    # Names of functions, lets and methods to be copied.
    found: set[str] = set(by_type)
    everything = [(n, d) for n, d in defs.items()] + [(n, m) for (n, _), m in methods.items()]
    changed = True
    while changed:
        changed = False
        for n, d in everything:
            body = d.value if isinstance(d, TLetDecl) else d.body
            if n not in found and depends(d.scheme.body, body, {}, found.__contains__):
                found.add(n)
                changed = True

    count = 0

    def use(g: _Generic, t: ty.Mono) -> str:
        """The name of g's copy for type t."""
        nonlocal count
        # Nothing has a type that is still open here, as in `None == None`.
        t = _at(t, dict.fromkeys(ty.free_vars(t), ty.T_UNIT))
        if t not in g.copies:
            count += 1
            name = f"{g.name}${count}"
            g.copies[t] = (name, None)
            sub: ty.Subst = {}
            _match_type(g.typ, t, sub)
            with g.growth.at(t) as times:
                g.copies[t] = (name, g._make(name, sub, times > _LARGER_COPIES))
        return g.copies[t][0]

    Scope = dict[str, "_Generic | None"]    # None: a local name like any other

    def expr(e: TExpr, sub: ty.Subst, scope: Scope) -> TExpr:
        def go(x: TExpr) -> TExpr:
            return expr(x, sub, scope)

        t = _at(e.typ, sub)
        match e:
            case TVar(name=n):
                if n in scope:
                    g = scope[n]
                elif n in generics:
                    g = generics[n]
                elif n in tprog.bare:
                    return stop(t)
                else:
                    g = None
                    if n in found and isinstance(t, ty.TFn):
                        g = generic_methods.get((n, _type_name(t.param)))
                    if g is None and n in by_type:
                        nowhere.add(n)
                return TVar(use(g, t) if g else n, t)
            case TTupleExpr(elems=es):
                return TTupleExpr(tuple(map(go, es)), t)
            case TApply(fn=f, args=args):
                return TApply(go(f), tuple(map(go, args)), t)
            case TBinOp(op=op, left=l, right=r):
                return TBinOp(op, go(l), go(r), t)
            case TUnaryOp(op=op, operand=x):
                return TUnaryOp(op, go(x), t)
            case TLetExpr(name=n, value=v, body=b):
                v_typ = _at(v.typ, sub)
                if not depends(v_typ, v, sub,
                               lambda m: bool(scope[m]) if m in scope else m in found):
                    return TLetExpr(n, go(v), expr(b, sub, {**scope, n: None}), t)
                g = _Generic(n, v_typ, lambda _, s, __: expr(v, {**sub, **s}, scope))
                body = expr(b, sub, {**scope, n: g})
                if not g.copies:
                    return TLetExpr(n, go(v), body, t)
                for name, value in g.copies.values():
                    body = TLetExpr(name, value, body, t)
                return body
            case TIfExpr(cond=c, then_=a, else_=b):
                return TIfExpr(go(c), go(a), go(b), t)
            case TMatchExpr(scrutinee=s, arms=arms):
                return TMatchExpr(go(s), tuple(
                    (p, expr(b, sub, {**scope, **dict.fromkeys(_pat_bound(p))}))
                    for p, b in arms), t)
            case TLambda(params=ps, body=b):
                return TLambda(
                    tuple((n, _at(u, sub)) for n, u in ps),
                    expr(b, sub, {**scope, **dict.fromkeys(n for n, _ in ps)}), t)
            case _:
                return replace(e, typ=t)

    def stop(t: ty.Mono) -> TExpr:
        """Stop there, if the program ever comes that far."""
        return TMatchExpr(TTupleExpr((), ty.T_UNIT), (), t)

    def function(d: TFnDecl, name: str, sub: ty.Subst, stops: bool = False) -> TFnDecl:
        if stops:
            body = stop(_at(d.body.typ, sub))
        else:
            body = expr(d.body, sub, dict.fromkeys(n for n, _ in d.params))
        return replace(d, name=name, body=body,
                       params=tuple((n, _at(u, sub)) for n, u in d.params))

    def generic(name: str, d: TFnDecl | TLetDecl) -> _Generic:
        if isinstance(d, TFnDecl):
            make = lambda n, sub, stops: function(d, n, sub, stops)
        else:
            make = lambda n, sub, _: replace(d, name=n, value=expr(d.value, sub, {}))
        return _Generic(name, d.scheme.body, make)

    generics = {n: generic(n, d) for n, d in defs.items() if n in found}
    generic_methods = {
        (n, tn): generic(f"{n}${tn}", m) for (n, tn), m in methods.items() if n in found
    }

    done: list = []     # declarations, and the generic ones whose copies go there
    for d in tprog.decls:
        match d:
            case TFnDecl(name=n) | TLetDecl(name=n) if n in generics:
                if defs[n] is d:
                    done.append(generics[n])
            case TFnDecl():
                done.append(function(d, d.name, {}))
            case TLetDecl():
                done.append(replace(d, value=expr(d.value, {}, {})))
            case TImplDecl(methods=ms):
                done.append(replace(d, methods=tuple(
                    function(m, m.name, {})
                    for m in ms if m.name not in by_type)))
            case _:
                done.append(d)
    done.extend(generic_methods.values())

    decls: list = []
    for d in done:
        decls.extend([c for _, c in d.copies.values()] if isinstance(d, _Generic) else [d])
    for (n, _), m in methods.items():
        if n in nowhere:
            nowhere.remove(n)
            decls.append(replace(m, params=m.params[:1], body=stop(m.body.typ)))
    return replace(tprog, decls=tuple(decls))


# -- Main lowerer --

class Lowerer:
    def __init__(self) -> None:
        self._tac          = TAC()
        self._global_fns:  set[str] = set(_BUILTINS)
        self._lambda_ctr:  int      = 0
        self._type_tags:   dict[str, list[str]] = {}  # type_name -> [constructor tags]
        self._trait_impls: dict[str, list[str]] = {}  # method_name -> [type_names]
        self._global_lets: set[str]             = set()  # top-level let names
        self._show_impls:  dict[str, str]       = {}  # type_name -> "show$TypeName"
        self._global_arity: dict[str, int]      = {}  # user fn/method name -> #params
        # type name -> its constructors and their field types, where TVar(i) is
        # parameter i of the type
        self._variants: dict[str, list[tuple[str, tuple[ty.Mono, ...]]]] = {
            "List":   [("Nil", ()),
                       ("Cons", (ty.TVar(0), ty.TApp("List", (ty.TVar(0),))))],
            "Result": [("Ok", (ty.TVar(0),)), ("Err", (ty.TVar(1),))],
        }
        self._equalities: dict[ty.Mono, str]    = {}  # type -> function that compares it
        self._growths:    dict[str | None, _Growth] = {}  # type name -> its types met
        self._has_string_order: bool            = False

    # -- Program entry --

    def lower(self, tprog: TProgram) -> TAC:
        tprog = _separate_names(_one_type_each(tprog))

        # Collect type declarations, trait impls, and global let names.
        for decl in tprog.decls:
            if isinstance(decl, TTypeDecl) and decl.variants is not None:
                self._type_tags[decl.name] = [v.name for v in decl.variants]
                number = {v.id: ty.TVar(i) for i, v in enumerate(decl.tvars) if v}
                self._variants[decl.name] = [
                    (v.name, tuple(_at(f, number) for f in v.payload))
                    for v in decl.variants
                ]
            elif isinstance(decl, TImplDecl) and decl.trait_name != "Copy":
                for m in decl.methods:
                    self._trait_impls.setdefault(m.name, []).append(decl.for_type)
            elif isinstance(decl, TLetDecl):
                self._global_lets.add(decl.name)

        # Register all top-level function names before lowering bodies so
        # mutual recursion and forward references work.
        for decl in tprog.decls:
            if isinstance(decl, TFnDecl):
                self._global_fns.add(decl.name)
                self._global_arity[decl.name] = len(decl.params)
            elif isinstance(decl, TImplDecl):
                for m in decl.methods:
                    mn = m.name + "$" + decl.for_type
                    self._global_fns.add(mn)
                    self._global_arity[mn] = len(m.params)

        # Register trait dispatch stubs as global functions so call sites
        # emit ICall("describe", [x]) instead of IClosureCall(Tmp("describe"), x).
        # A stub takes as many parameters as every impl of the method does; an impl
        # that names more of them gets the rest through a closure.
        for method_name, type_names in self._trait_impls.items():
            self._global_fns.add(method_name)
            if method_name not in _BUILTINS:
                self._global_arity[method_name] = min(
                    self._global_arity[f"{method_name}${tn}"] for tn in type_names
                )

        # Compute show_impls before lowering so _lower_apply can route show(x)
        # to show$TypeName when x has a user-defined Show impl.
        self._show_impls = {
            tn: f"show${tn}"
            for tn in self._trait_impls.get("show", [])
        }

        # Collect top-level let declarations; they become a __global_init__ fn.
        global_lets: list[tuple[str, object]] = [
            (d.name, d.value)
            for d in tprog.decls
            if isinstance(d, TLetDecl)
        ]
        if global_lets:
            init_fn  = Function("__global_init__", ())
            init_env: dict[str, Val] = {}
            for gname, gexpr in global_lets:
                v = self._expr(gexpr, init_fn, init_env)
                dst = Tmp(gname)
                init_fn.emit(IAssign(dst, v))
                init_env[gname] = dst
            init_fn.emit(IReturn(Const(None)))
            self._tac.add(init_fn)

        for decl in tprog.decls:
            match decl:
                case TFnDecl():
                    self._tac.add(self._lower_fn(decl))
                case TImplDecl(for_type=ft, methods=methods):
                    for m in methods:
                        fn = self._lower_impl_method(m, ft)
                        self._tac.add(fn)
                case _:
                    pass   # TTypeDecl / TLetDecl: handled above

        # Generate one dispatch stub per trait method.
        # Skip methods that are builtins — they are routed statically in _lower_apply.
        for method_name, type_names in self._trait_impls.items():
            if method_name in _BUILTINS:
                continue
            self._tac.add(self._make_dispatch_stub(method_name, type_names))

        self._tac.global_names = frozenset(self._global_lets)
        return self._tac

    # -- Function declarations --

    def _lower_fn(self, decl: TFnDecl) -> Function:
        params = tuple(n for n, _ in decl.params)
        fn  = Function(decl.name, params)
        env: dict[str, Val] = {n: Tmp(n) for n in params}
        result = self._expr(decl.body, fn, env)
        fn.emit(IReturn(result))
        return fn

    def _lower_impl_method(self, decl: TFnDecl, for_type: str) -> Function:
        """Trait implementation method — mangled name: method$Type."""
        mangled = decl.name + "$" + for_type
        params  = tuple(n for n, _ in decl.params)
        fn  = Function(mangled, params)
        env: dict[str, Val] = {n: Tmp(n) for n in params}
        result = self._expr(decl.body, fn, env)
        fn.emit(IReturn(result))
        return fn

    def _make_dispatch_stub(self, method: str, type_names: list[str]) -> Function:
        """Generate a runtime-dispatch function for a trait method.

        Checks the constructor tag of the first argument against each
        implementing type's constructors and calls method$Type with all the
        arguments for the first match.
        Falls through to __lark_match_fail if no type matches.
        """
        params = tuple(f"$x{i}" for i in range(self._global_arity[method]))
        fn  = Function(method, params)
        dst = fn.fresh("r")
        l_end = fn.label("dispatch_end")

        tag_tmp = fn.fresh("tag")
        fn.emit(IGetTag(tag_tmp, Tmp(params[0])))

        # Pre-generate one arm label per implementing type that has known constructors.
        arm_labels: dict[str, str] = {
            tn: fn.label(f"arm_{tn}")
            for tn in type_names
            if self._type_tags.get(tn)
        }

        # Emit tag-check chain: for each tag of each implementing type, jump to
        # the arm on match, otherwise fall through to the next check.
        for type_name in type_names:
            tags = self._type_tags.get(type_name, [])
            if not tags:
                continue
            l_arm = arm_labels[type_name]
            for tag in tags:
                eq_tmp = fn.fresh("eq")
                l_next = fn.label("nxt")
                fn.emit(IBinOp(eq_tmp, "==", tag_tmp, Const(tag)))
                fn.emit(ICondJump(eq_tmp, l_arm, l_next))
                fn.emit(ILabel(l_next))

        # No type matched.
        fn.emit(ICall(None, "__lark_match_fail", ()))

        # Arm bodies: call method$Type, assign to shared dst, jump to end.
        args = tuple(Tmp(p) for p in params)
        for type_name in type_names:
            if not self._type_tags.get(type_name):
                continue
            fn.emit(ILabel(arm_labels[type_name]))
            fn.emit(IAssign(dst, self._call(f"{method}${type_name}", args, fn)))
            fn.emit(IJump(l_end))

        fn.emit(ILabel(l_end))
        fn.emit(IReturn(dst))
        return fn

    # -- Expression lowering --

    def _expr(self, expr: TExpr, fn: Function, env: dict[str, Val]) -> Val:
        """Lower expr, emit instructions into fn, return the result Val."""
        match expr:

            case TLit(value=v):
                return Const(v)

            case TVar(name=n):
                if n in env:
                    return env[n]
                # Global function used as a value.  A closure is invoked with
                # the (env, arg) convention (a0=env, a1=arg), but a top-level fn
                # `f(x)` expects its first arg in a0 — so pointing a closure
                # record straight at `f` feeds it the record instead of the arg.
                # Eta-expand instead: `f` is a call of `f` that still waits for
                # all its arguments.
                if self._global_arity.get(n, 0) >= 1:
                    return self._call(n, (), fn)
                if n in _BUILTINS:
                    return self._waiting(expr, (), fn)
                if n in self._global_fns:
                    dst = fn.fresh("fn")
                    fn.emit(IAllocClosure(dst, n, ()))
                    return dst
                if n in self._global_lets:
                    # asm resolves top-level `let` names via the global-var table.
                    return Tmp(n)
                # Reached only when infer accepted a name the lowerer does not
                # know — almost always a builtin present in cek/infer but missing
                # from lower._BUILTINS (and hence the whole RV32 backend). Fail
                # loudly HERE: the old silent `return Tmp(n)` emitted a read of an
                # unassigned register, which downstream became a jump to garbage
                # (this is exactly how 24_stringprims used to crash).
                raise RuntimeError(
                    f"lower: unbound name {n!r} — not a param, global fn, or "
                    f"top-level let. If it is a builtin, register it in "
                    f"lower._BUILTINS AND the RV32 backend (riscv_asm.RUNTIME_STUBS "
                    f"+ riscv_vm stub_map + tac_vm._BUILTINS).")

            case TCon(typ=ty.TFn()):
                # A constructor that has not got its fields yet is a function.
                return self._waiting(expr, (), fn)

            case TCon(name=n):
                if n == "True":  return Const(True)
                if n == "False": return Const(False)
                # Nullary user constructor.
                dst = fn.fresh()
                fn.emit(IAlloc(dst, n, ()))
                return dst

            case TTupleExpr(elems=()):
                return Const(None)   # unit

            case TTupleExpr(elems=elems):
                fields = tuple(self._expr(e, fn, env) for e in elems)
                dst = fn.fresh()
                fn.emit(IAlloc(dst, "()", fields))
                return dst

            case TBinOp(op=op, left=l, right=r, typ=t):
                lv = self._expr(l, fn, env)
                rv = self._expr(r, fn, env)
                dst = fn.fresh()
                op = {"and": "&&", "or": "||"}.get(op, op)
                if op == '+' and t == ty.T_STRING:
                    fn.emit(ICall(dst, '__str_concat', [lv, rv]))
                elif t == ty.T_FLOAT and op in ('+', '-', '*', '/'):
                    _float_arith = {'+':"__float_add", '-':"__float_sub",
                                    '*':"__float_mul", '/':"__float_div"}[op]
                    fn.emit(ICall(dst, _float_arith, [lv, rv]))
                elif t == ty.T_BOOL and l.typ == ty.T_FLOAT and op in ('<', '<=', '>', '>='):
                    _float_cmp = {'<':"__float_lt", '<=':"__float_le",
                                  '>':"__float_gt", '>=':"__float_ge"}[op]
                    fn.emit(ICall(dst, _float_cmp, [lv, rv]))
                elif op in ('==', '!=') and l.typ not in (ty.T_INT, ty.T_BOOL):
                    same = self._equal(l.typ, lv, rv, fn)
                    if op == '==':
                        return same
                    fn.emit(IUnary(dst, "not", same))
                elif l.typ == ty.T_STRING:
                    fn.emit(IBinOp(dst, op, self._string_order(lv, rv, fn), Const(0)))
                else:
                    if op == '/' and not (isinstance(rv, Const) and rv.value):
                        self._nonzero(rv, fn)
                    fn.emit(IBinOp(dst, op, lv, rv))
                return dst

            case TUnaryOp(op=op, operand=e, typ=t):
                v   = self._expr(e, fn, env)
                dst = fn.fresh()
                if op == "-" and t == ty.T_FLOAT:
                    # Times -1, as 0.0 - x would lose the sign of a zero.
                    fn.emit(ICall(dst, "__float_mul", (v, Const(-1.0))))
                else:
                    fn.emit(IUnary(dst, op, v))
                return dst

            case TLetExpr(name=n, value=v_expr, body=body):
                v       = self._expr(v_expr, fn, env)
                new_env = {**env, n: v}
                return self._expr(body, fn, new_env)

            case TIfExpr(cond=c, then_=t, else_=e):
                return self._lower_if(c, t, e, fn, env)

            case TMatchExpr(scrutinee=s, arms=arms):
                return self._lower_match(s, arms, fn, env)

            case TApply(fn=fn_expr, args=args):
                return self._lower_apply(fn_expr, args, fn, env)

            case TLambda(params=params, body=body):
                return self._lower_lambda(params, body, fn, env)

            case _:
                raise RuntimeError(f"lower: unhandled expr {type(expr).__name__}")

    # -- Comparison --

    def _equal(self, t: ty.Mono, l: Val, r: Val, fn: Function) -> Val:
        """`l == r` for two values of type t: the same constructor with the same
        contents, all the way down."""
        dst = fn.fresh("eq")
        if t == ty.T_FLOAT:
            # Not the same as equal bits: 0.0 is -0.0, and a NaN differs from itself.
            le, ge = fn.fresh("eq"), fn.fresh("eq")
            fn.emit(ICall(le, "__float_le", (l, r)))
            fn.emit(ICall(ge, "__float_ge", (l, r)))
            fn.emit(IBinOp(dst, "&&", le, ge))
        elif t == ty.T_STRING:
            fn.emit(IBinOp(dst, "==", self._string_order(l, r, fn), Const(0)))
        elif t == ty.T_UNIT:
            fn.emit(IAssign(dst, Const(True)))
        elif isinstance(t, (ty.TFn, ty.TVar)):
            # Functions cannot be compared; the program stops, as in cek.py. It
            # stops too if nothing says what type the values have.
            fn.emit(ICall(None, "__lark_match_fail", ()))
            fn.emit(IAssign(dst, Const(False)))
        elif isinstance(t, ty.TTup) or self._variants_of(t) is not None:
            with self._growths.setdefault(_type_name(t), _Growth()).at(t) as times:
                if times > _LARGER_EQUALITIES:
                    raise RuntimeError(f"lower: cannot compare values of type "
                                       f"{_type_name(t)}: it holds itself at an ever "
                                       f"larger type")
                fn.emit(ICall(dst, self._equality(t), (l, r)))
        else:
            fn.emit(IBinOp(dst, "==", l, r))
        return dst

    def _variants_of(self, t: ty.Mono) -> list[tuple[str, tuple[ty.Mono, ...]]] | None:
        """The constructors of a data type, with the types of their fields."""
        match t:
            case ty.TCon(name=n):         args = ()
            case ty.TApp(head=n, args=args): pass
            case _:                       return None
        if n not in self._variants:
            return None
        sub = dict(enumerate(args))
        return [(tag, tuple(_at(f, sub) for f in fields))
                for tag, fields in self._variants[n]]

    def _equality(self, t: ty.Mono) -> str:
        """The name of the function that compares two values of the data or tuple
        type t; it is made the first time it is asked for."""
        if t in self._equalities:
            return self._equalities[t]
        name = self._equalities[t] = f"__eq${len(self._equalities) + 1}"
        l, r = Tmp("$l"), Tmp("$r")
        fn   = Function(name, (l.name, r.name))
        differ = fn.label("differ")

        def fields(types: tuple[ty.Mono, ...]) -> None:
            """Compare the fields from left to right, and return."""
            for i, f in enumerate(types):
                a, b = fn.fresh("fld"), fn.fresh("fld")
                fn.emit(IGetField(a, l, i))
                fn.emit(IGetField(b, r, i))
                same = self._equal(f, a, b, fn)
                if i == len(types) - 1:
                    # The last one decides, and so a long list takes no stack.
                    fn.emit(IReturn(same))
                else:
                    l_next = fn.label("same")
                    fn.emit(ICondJump(same, l_next, differ))
                    fn.emit(ILabel(l_next))

        if isinstance(t, ty.TTup):
            fields(t.elems)
        else:
            tag, other = fn.fresh("tag"), fn.fresh("tag")
            fn.emit(IGetTag(tag, l))
            fn.emit(IGetTag(other, r))
            same, l_same = fn.fresh("eq"), fn.label("same")
            fn.emit(IBinOp(same, "==", tag, other))
            fn.emit(ICondJump(same, l_same, differ))
            fn.emit(ILabel(l_same))
            for con, types in self._variants_of(t) or ():
                if types:
                    is_con, l_con, l_next = fn.fresh("eq"), fn.label("con"), fn.label("next")
                    fn.emit(IBinOp(is_con, "==", tag, Const(con)))
                    fn.emit(ICondJump(is_con, l_con, l_next))
                    fn.emit(ILabel(l_con))
                    fields(types)
                    fn.emit(ILabel(l_next))
            fn.emit(IReturn(Const(True)))
        fn.emit(ILabel(differ))
        fn.emit(IReturn(Const(False)))
        self._tac.add(fn)
        return name

    def _string_order(self, l: Val, r: Val, fn: Function) -> Val:
        """An Int that is to 0 as the string l is to the string r."""
        name = "__string_order"
        if not self._has_string_order:
            self._has_string_order = True
            a, b, i = Tmp("$l"), Tmp("$r"), Tmp("$i")
            f = Function(name, (a.name, b.name, i.name))
            x, y, same, end = f.fresh(), f.fresh(), f.fresh("eq"), f.fresh("eq")
            l_same, l_differ = f.label("same"), f.label("differ")
            l_end, l_next    = f.label("end"), f.label("next")
            # Past the end there is a -1, which comes before every character.
            f.emit(ICall(x, "string_index", (a, i)))
            f.emit(ICall(y, "string_index", (b, i)))
            f.emit(IBinOp(same, "==", x, y))
            f.emit(ICondJump(same, l_same, l_differ))
            f.emit(ILabel(l_differ))
            diff = f.fresh()
            f.emit(IBinOp(diff, "-", x, y))
            f.emit(IReturn(diff))
            f.emit(ILabel(l_same))
            f.emit(IBinOp(end, "<", x, Const(0)))
            f.emit(ICondJump(end, l_end, l_next))
            f.emit(ILabel(l_end))
            f.emit(IReturn(Const(0)))
            f.emit(ILabel(l_next))
            j, rest = f.fresh(), f.fresh("r")
            f.emit(IBinOp(j, "+", i, Const(1)))
            f.emit(ICall(rest, name, (a, b, j)))
            f.emit(IReturn(rest))
            self._tac.add(f)
        dst = fn.fresh()
        fn.emit(ICall(dst, name, (l, r, Const(0))))
        return dst

    # -- If / else --

    def _nonzero(self, divisor: Val, fn: Function) -> None:
        """Stop the program if the divisor is 0. RISC-V would divide by it without
        a word, and in C anything may happen."""
        l_zero = fn.label("zero")
        l_ok   = fn.label("ok")
        is_zero = fn.fresh()
        fn.emit(IBinOp(is_zero, "==", divisor, Const(0)))
        fn.emit(ICondJump(is_zero, l_zero, l_ok))
        fn.emit(ILabel(l_zero))
        fn.emit(ICall(None, "__lark_div_zero", ()))
        fn.emit(IJump(l_ok))
        fn.emit(ILabel(l_ok))

    def _lower_if(
        self, cond: TExpr, then_: TExpr, else_: TExpr,
        fn: Function, env: dict[str, Val],
    ) -> Val:
        cv     = self._expr(cond, fn, env)
        l_then = fn.label("then")
        l_else = fn.label("else")
        l_end  = fn.label("end")
        dst    = fn.fresh("r")

        fn.emit(ICondJump(cv, l_then, l_else))

        fn.emit(ILabel(l_then))
        tv = self._expr(then_, fn, env)
        fn.emit(IAssign(dst, tv))
        fn.emit(IJump(l_end))

        fn.emit(ILabel(l_else))
        ev = self._expr(else_, fn, env)
        fn.emit(IAssign(dst, ev))
        fn.emit(IJump(l_end))

        fn.emit(ILabel(l_end))
        return dst

    # -- Match --

    def _lower_match(
        self, scrut_expr: TExpr,
        arms: tuple[tuple[TPat, TExpr], ...],
        fn: Function, env: dict[str, Val],
    ) -> Val:
        sv  = self._expr(scrut_expr, fn, env)
        dst = fn.fresh("r")
        l_end = fn.label("match_end")

        for pat, body in arms:
            l_body = fn.label("arm")
            l_next = fn.label("next")

            # Emit checks: fall through to l_next if no match.
            self._pat_check(pat, sv, fn, l_body, l_next)

            fn.emit(ILabel(l_body))
            arm_env = dict(env)
            self._pat_bind(pat, sv, fn, arm_env)
            body_val = self._expr(body, fn, arm_env)
            fn.emit(IAssign(dst, body_val))
            fn.emit(IJump(l_end))

            fn.emit(ILabel(l_next))

        # Dead code if match is exhaustive, but emit a trap anyway.
        fn.emit(ICall(None, "__lark_match_fail", ()))
        if not arms:
            fn.emit(IAssign(dst, Const(None)))   # C must have seen the name
        fn.emit(ILabel(l_end))
        return dst

    def _pat_check(
        self, pat: TPat, sv: Val,
        fn: Function, l_match: str, l_fail: str,
    ) -> None:
        """Emit a check: jump to l_match if pat matches sv, else l_fail."""
        match pat:
            case TPWild() | TPVar():
                fn.emit(IJump(l_match))

            case TPLit(value=v) if isinstance(v, (str, float)):
                t = ty.T_STRING if isinstance(v, str) else ty.T_FLOAT
                fn.emit(ICondJump(self._equal(t, sv, Const(v), fn), l_match, l_fail))

            case TPLit(value=v):
                cmp = fn.fresh("eq")
                fn.emit(IBinOp(cmp, "==", sv, Const(v)))
                fn.emit(ICondJump(cmp, l_match, l_fail))

            case TPCon(name=tag, args=sub_pats):
                if tag in ("True", "False") and not sub_pats:
                    cmp = fn.fresh("eq")
                    fn.emit(IBinOp(cmp, "==", sv, Const(tag == "True")))
                    fn.emit(ICondJump(cmp, l_match, l_fail))
                    return
                tag_tmp = fn.fresh("tag")
                fn.emit(IGetTag(tag_tmp, sv))
                tag_ok = fn.fresh("tag_ok")
                fn.emit(IBinOp(tag_ok, "==", tag_tmp, Const(tag)))
                if not sub_pats:
                    fn.emit(ICondJump(tag_ok, l_match, l_fail))
                else:
                    # Also need to check sub-patterns — chain checks.
                    l_tag_ok = fn.label("tag_ok")
                    fn.emit(ICondJump(tag_ok, l_tag_ok, l_fail))
                    fn.emit(ILabel(l_tag_ok))
                    # Check each sub-pattern against the corresponding field.
                    for i, sp in enumerate(sub_pats):
                        field_tmp = fn.fresh("fld")
                        fn.emit(IGetField(field_tmp, sv, i))
                        l_sub_ok = fn.label("sub")
                        self._pat_check(sp, field_tmp, fn, l_sub_ok, l_fail)
                        fn.emit(ILabel(l_sub_ok))
                    fn.emit(IJump(l_match))

            case TPTuple(elems=sub_pats):
                for i, sp in enumerate(sub_pats):
                    field_tmp = fn.fresh("fld")
                    fn.emit(IGetField(field_tmp, sv, i))
                    l_sub_ok = fn.label("sub")
                    self._pat_check(sp, field_tmp, fn, l_sub_ok, l_fail)
                    fn.emit(ILabel(l_sub_ok))
                fn.emit(IJump(l_match))

    def _pat_bind(
        self, pat: TPat, sv: Val,
        fn: Function, env: dict[str, Val],
    ) -> None:
        """Add pattern-bound names to env, emitting IGetField as needed."""
        match pat:
            case TPWild() | TPLit():
                pass
            case TPVar(name=n):
                env[n] = sv
            case TPCon(args=sub_pats):
                for i, sp in enumerate(sub_pats):
                    field_tmp = fn.fresh("f")
                    fn.emit(IGetField(field_tmp, sv, i))
                    self._pat_bind(sp, field_tmp, fn, env)
            case TPTuple(elems=sub_pats):
                for i, sp in enumerate(sub_pats):
                    field_tmp = fn.fresh("f")
                    fn.emit(IGetField(field_tmp, sv, i))
                    self._pat_bind(sp, field_tmp, fn, env)

    # -- Application --

    def _lower_apply(
        self, fn_expr: TExpr, args: tuple[TExpr, ...],
        fn: Function, env: dict[str, Val],
    ) -> Val:
        match fn_expr:
            case TVar(name=n) if (n in _BUILTINS and n not in self._global_arity
                                  and len(args) < len(_params(fn_expr.typ))):
                return self._waiting(
                    fn_expr, tuple(self._expr(a, fn, env) for a in args), fn)

            case TVar(name=n) if n in ("string_to_int", "string_to_float"):
                # Result-returning prims: a raw stub parses and returns a heap
                # pair [flag, payload]; we wrap it in Ok/Err here so the tag ids
                # get numbered by asm._collect_tags exactly like user Ok/Err.
                return self._lower_string_to_result(n, args, fn, env)

            case TVar(name="min" | "max" as n):
                # `if a <= b then a else b`, with each argument worked out once.
                a, b  = (TVar(p, ty.T_INT) for p in ("$arg0", "$arg1"))
                given = {p: self._expr(arg, fn, env)
                         for p, arg in zip(("$arg0", "$arg1"), args)}
                first = TBinOp("<=" if n == "min" else ">=", a, b, ty.T_BOOL)
                return self._lower_if(first, a, b, fn, given)

            case TVar(name=n) if n in self._global_fns:
                # Static call — as many args at once as the function takes.
                arg_vals = tuple(self._expr(a, fn, env) for a in args)
                if n in self._global_arity:
                    return self._call(n, arg_vals, fn)
                if n == "show":
                    return self._show(args[0].typ, arg_vals[0], fn)
                dst = fn.fresh()
                fn.emit(ICall(dst, n, arg_vals))
                return dst

            case TCon() if len(args) < len(_params(fn_expr.typ)):
                return self._waiting(
                    fn_expr, tuple(self._expr(a, fn, env) for a in args), fn)

            case TCon(name=tag):
                # Constructor application — build an ADT record.
                field_vals = tuple(self._expr(a, fn, env) for a in args)
                dst = fn.fresh()
                fn.emit(IAlloc(dst, tag, field_vals))
                return dst

            case _:
                # Indirect call through a closure (curried, one arg at a time).
                closure_val = self._expr(fn_expr, fn, env)
                result: Val = closure_val
                for arg in args:
                    arg_val = self._expr(arg, fn, env)
                    dst     = fn.fresh()
                    fn.emit(IClosureCall(dst, result, arg_val))
                    result = dst
                return result

    def _show(self, typ: ty.Mono, val: Val, fn: Function) -> Val:
        """Show val the way its type says: a word at run time does not say it."""
        head = _type_name(typ)
        dst = fn.fresh()
        if head in self._show_impls:
            fn.emit(ICall(dst, self._show_impls[head], (val,)))
        elif typ == ty.T_STRING:
            return val
        elif typ == ty.T_FLOAT:
            fn.emit(ICall(dst, "__show_float", (val,)))
        elif typ == ty.T_BOOL:
            fn.emit(ICall(dst, "__show_bool", (val,)))
        elif typ == ty.T_INT:
            fn.emit(ICall(dst, "show", (val,)))
        else:
            # The type has no Show. Stop there, if the program ever comes that far.
            fn.emit(ICall(None, "__lark_match_fail", ()))
            return Const(None)
        return dst

    def _waiting(self, f: TVar | TCon, args: tuple[Val, ...], fn: Function) -> Val:
        """A builtin or a constructor that waits for the arguments it has not got,
        as in _call. Its type says how many they are, and which show it is."""
        params = _params(f.typ)
        given  = tuple(f"$arg{i}" for i in range(len(args)))
        rest   = tuple((f"$eta{i}", t) for i, t in enumerate(params[len(args):]))
        body   = TApply(
            f,
            tuple(TVar(p, t) for p, t in zip(given, params)) + tuple(TVar(p, t) for p, t in rest),
            ty.T_UNIT,
        )
        return self._lower_lambda(rest, body, fn, dict(zip(given, args)))

    def _call(self, name: str, args: tuple[Val, ...], fn: Function) -> Val:
        """Call a function of known arity with any number of arguments.

        Functions are curried in the source but take all their parameters at
        once here.  With too few arguments the result is a closure that waits
        for the rest: `fn(a_i,..,a_k) => f(<args>, a_i,..,a_k)`.  With too many,
        the call returns a closure, and the rest go to it one at a time.
        """
        arity = self._global_arity[name]
        if len(args) < arity:
            given = tuple(f"$arg{i}" for i in range(len(args)))
            rest  = tuple(f"$eta{i}" for i in range(arity - len(args)))
            body  = TApply(
                TVar(name, ty.T_UNIT),
                tuple(TVar(p, ty.T_UNIT) for p in given + rest),
                ty.T_UNIT,
            )
            return self._lower_lambda(
                tuple((p, ty.T_UNIT) for p in rest), body, fn, dict(zip(given, args)))
        result = fn.fresh()
        fn.emit(ICall(result, name, args[:arity]))
        for arg in args[arity:]:
            dst = fn.fresh()
            fn.emit(IClosureCall(dst, result, arg))
            result = dst
        return result

    def _lower_string_to_result(
        self, name: str, args: tuple[TExpr, ...],
        fn: Function, env: dict[str, Val],
    ) -> Val:
        """Lower string_to_int / string_to_float into a Result-producing sequence.

        The runtime stub `__<name>_raw` parses the string and returns a heap
        record it fabricates as [word0, flag@word1, payload@word2] (flag=1 → Ok
        payload, flag=0 → Err payload).  We branch on the flag and build Ok/Err
        with IAlloc so their tag ids are assigned by asm._collect_tags in
        lock-step with any user-written Ok/Err.

        REPRESENTATION CONTRACT (OPTIMIZE.md §8d item [5], part a) — the two
        IGetField reads below and the stub's 3-word packing MUST agree: IGetField
        reads field `idx` from word `(idx+1)` (word0 is the ADT tag slot, skipped),
        so IGetField(_,raw,0)=flag lands on word1 and IGetField(_,raw,1)=payload on
        word2 — exactly the layout `riscv_vm._rt_string_to_{int,float}_raw` writes
        with `pack_into('<III', mem, rec, 0, <word0>, flag, payload)`. The stub is
        NOT a real ADT (no constructor, no tag), it just borrows the ADT field
        offsets. If asm/lower ever change IGetField's `(idx+1)*4` offset, BOTH this
        function and those two VM stubs must move together; no test isolates this
        coupling (the corpus checks end-to-end output, not the intermediate word)."""
        argv = self._expr(args[0], fn, env)
        raw  = fn.fresh()
        fn.emit(ICall(raw, "__" + name + "_raw", (argv,)))
        flag    = fn.fresh()
        payload = fn.fresh()
        fn.emit(IGetField(flag, raw, 0))
        fn.emit(IGetField(payload, raw, 1))
        l_ok  = fn.label("res_ok")
        l_err = fn.label("res_err")
        l_end = fn.label("res_end")
        dst   = fn.fresh("r")
        fn.emit(ICondJump(flag, l_ok, l_err))
        fn.emit(ILabel(l_ok))
        ok = fn.fresh()
        fn.emit(IAlloc(ok, "Ok", (payload,)))
        fn.emit(IAssign(dst, ok))
        fn.emit(IJump(l_end))
        fn.emit(ILabel(l_err))
        er = fn.fresh()
        fn.emit(IAlloc(er, "Err", (payload,)))
        fn.emit(IAssign(dst, er))
        fn.emit(IJump(l_end))
        fn.emit(ILabel(l_end))
        return dst

    # -- Lambda / closure conversion --

    def _lower_lambda(
        self, params: tuple[tuple[str, object], ...],
        body: TExpr,
        fn: Function, env: dict[str, Val],
    ) -> Val:
        """Lift the lambda to a top-level function; return a closure value."""
        # Desugar multi-param lambdas into curried single-param closures,
        # matching the CEK machine's make_closure convention.
        if len(params) > 1:
            inner = TLambda(params[1:], body, ty.T_UNIT)
            return self._lower_lambda(params[:1], inner, fn, env)

        param_names  = frozenset(n for n, _ in params)
        # Free variables in the body that are neither params nor global names.
        # Global lets are excluded — they are accessed via Tmp(name) which falls
        # back to _globals at runtime; they must not be captured in the closure.
        all_bound    = param_names | self._global_fns | _BUILTINS | self._global_lets
        free         = sorted(
            _free(body, all_bound) - self._global_fns - _BUILTINS - self._global_lets
        )

        # Fresh name for the lifted function.
        lam_name    = f"{fn.name}$lam{self._lambda_ctr}"
        self._lambda_ctr += 1
        self._global_fns.add(lam_name)

        # All lifted closures use (env, param) so the runtime calling convention
        # is uniform regardless of whether the closure captures anything.
        lam_params = ("env",) + tuple(n for n, _ in params)
        lam_fn = Function(lam_name, lam_params)

        # In the lifted function, free variables come from env fields.
        lam_env: dict[str, Val] = {n: Tmp(n) for n in lam_params}
        for i, fv in enumerate(free):
            fld = lam_fn.fresh("cap")
            lam_fn.emit(IGetField(fld, Tmp("env"), i))
            lam_env[fv] = fld

        result = self._expr(body, lam_fn, lam_env)
        lam_fn.emit(IReturn(result))
        self._tac.add(lam_fn)

        # At the call site, allocate a closure record.
        # Every name in free must be in env — if not, that is a compiler bug.
        captured = tuple(env[fv] for fv in free)
        dst = fn.fresh("clos")
        fn.emit(IAllocClosure(dst, lam_name, captured))
        return dst


# -- Entry point --

def lower(tprog: TProgram) -> TAC:
    return Lowerer().lower(tprog)


# -- CLI --

if __name__ == "__main__":
    import pprint
    from tac import pretty as tac_pretty

    if len(sys.argv) < 2:
        print("usage: lower.py <file.lark>", file=sys.stderr)
        sys.exit(1)

    import parser as _parser
    import infer  as _infer

    path  = sys.argv[1]
    prog  = _parser.parse_file(path)
    tprog = _infer.typecheck(prog, source_file=path)
    tac   = lower(tprog)
    print(tac_pretty(tac))
