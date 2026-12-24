"""
Lark type checker — Hindley-Milner inference (Algorithm W) with affine tracking.

Architecture: bidirectional, following the proof/ reference.
  - infer(env, tracked, expr) -> (TExpr, Mono, Subst)
       synthesises the type of expr.
  - check_fn_decl / check_let_decl: top-level declaration checkers.

Affine tracking:
  `tracked` is a dict[name -> use_count] containing only the locally-bound
  parameters (and any let-bound names) whose TYPE is concretely non-Copy at
  bind time.  Global names (builtins, top-level decls) are never in `tracked`.
  The checker raises AffineError when a tracked variable is used more than once.

  That cannot settle a name whose type is not known yet, or is a type variable that
  the callers choose.  _check_impls does, once every type is: see "Copy needs".

Recursion:
  Each fn declaration adds its own name to the local env with a fresh type var
  before checking the body, enabling direct and mutual recursion.

Entry point:
    typecheck(program: Program) -> TProgram   raises TypeError / AffineError
"""

from __future__ import annotations
import sys, os, pathlib
from collections.abc import Iterable
from dataclasses import dataclass, field, replace
sys.path.insert(0, os.path.dirname(__file__))

import parser as _parser

from tree import (
    Program, FnDecl, LetDecl, TypeDecl, TraitDecl, TraitMethod, ImplDecl,
    Variant,
    Expr, Lit, Var, Con, TupleExpr, Apply, BinOp, UnaryOp,
    LetExpr, IfExpr, MatchExpr, Lambda,
    Pat, PWild, PVar, PLit, PCon, PTuple,
    Type, TName, TApply as STApply, TFn as STFn, TUnit as STUnit, TTuple as STTuple,
    TRefine as STRefine,
    Param, Bound,
)
import ty
from ty import (
    Mono, Scheme, Fresh, Subst,
    TVar, TCon, TApp, TFn, TTup,
    apply, apply_scheme, compose, free_vars, free_vars_scheme, unify,
    T_INT, T_FLOAT, T_BOOL, T_STRING, T_UNIT, T_IO,
    t_list, t_result, t_fn, BUILTIN_COPY,
    pretty,
)
from typed_tree import (
    TProgram, TDecl, TFnDecl, TLetDecl, TTypeDecl, TVariant, TImplDecl,
    TExpr, TLit, TVar as XVar, TCon as XCon, TTupleExpr, TApply as XApply,
    TBinOp, TUnaryOp, TLetExpr, TIfExpr, TMatchExpr, TLambda,
    TPat, TPWild, TPVar, TPLit, TPCon, TPTuple,
)

Env     = dict[str, Scheme]
Tracked = dict[str, int]   # name -> use count for locally-bound affine vars


# -- Errors --

class TypeError(Exception):
    def __init__(self, msg: str) -> None:
        super().__init__(msg)

class AffineError(Exception):
    def __init__(self, name: str, msg: str | None = None) -> None:
        super().__init__(msg or f"affine variable '{name}' used more than once")

class TraitBoundError(Exception):
    def __init__(self, method: str, typ: ty.Mono) -> None:
        super().__init__(f"no Show instance for {pretty(typ)}")


# -- Copy check --

def is_copy(t: Mono, copy_types: frozenset[str]) -> bool:
    match t:
        case TVar():
            # Not known here.  What it turns out to be is seen to by _check_impls.
            return True
        case TCon(name=n):
            return n in copy_types
        case TApp(head=h, args=args):
            return h in copy_types and all(is_copy(a, copy_types) for a in args)
        case TFn():
            # Function values are freely reusable, since none may hold a value that
            # is not: see "Copy needs".
            return True
        case TTup(elems=elems):
            return all(is_copy(e, copy_types) for e in elems)


# -- Generalise / instantiate --

def generalise(env: Env, t: Mono) -> Scheme:
    env_fvs: set[int] = set()
    for sc in env.values():
        env_fvs |= free_vars_scheme(sc)
    qs = tuple(sorted(free_vars(t) - env_fvs))
    return Scheme(qs, t)


def instantiate(fresh: Fresh, sc: Scheme) -> Mono:
    if not sc.qs:
        return sc.body
    # A scheme may be numbered by another supply (a built-in, an import), so a fresh id can
    # be one it binds.  apply() chases chains and would take it for that variable: skip it.
    sub: Subst = {}
    for q in sc.qs:
        v = fresh.var()
        while v.id in sc.qs:
            v = fresh.var()
        sub[q] = v
    return apply(sub, sc.body)


# -- Convert syntactic type → monotype --

def syntype_to_mono(t: Type, tvar_env: dict[str, TVar], fresh: Fresh) -> Mono:
    """Convert a surface type (tree.py) to an internal monotype.

    tvar_env: maps lowercase type variable names to their allocated TVars.
    It is mutated as new type variables are encountered, so pass a shared
    dict when converting multiple fields of the same constructor.
    """
    match t:
        case TName(name=n):
            if n == "()":
                return T_UNIT
            if n[0].islower():
                if n not in tvar_env:
                    tvar_env[n] = fresh.var()
                return tvar_env[n]
            _builtins: dict[str, Mono] = {
                "Int": T_INT, "Float": T_FLOAT, "Bool": T_BOOL,
                "String": T_STRING, "IO": T_IO,
            }
            return _builtins.get(n, TCon(n))
        case STApply(name=n, args=args):
            return TApp(n, tuple(syntype_to_mono(a, tvar_env, fresh) for a in args))
        case STFn(param=p, result=r):
            return TFn(syntype_to_mono(p, tvar_env, fresh),
                       syntype_to_mono(r, tvar_env, fresh))
        case STUnit():
            return T_UNIT
        case STTuple(elems=elems):
            return TTup(tuple(syntype_to_mono(e, tvar_env, fresh) for e in elems))
        case STRefine(base=b):
            # Refinements ERASE here, and this single line is the whole interface
            # between the refinement layer and the HM core: {v:Int|p} is Int as far
            # as inference, generalisation and — decisively — the affine checker are
            # concerned.  The predicate is never traversed, so a name it mentions is
            # never `infer`red, so `tracked[n]` is never incremented: a predicate is a
            # mention, not a use.  refine.py's header argues why that is sound.
            return syntype_to_mono(b, tvar_env, fresh)


# -- Built-in operator types --

def _binop_type(op: str, fresh: Fresh) -> Mono:
    numeric = {"+", "-", "*", "/"}
    compare = {"==", "!=", "<", "<=", ">", ">="}
    if op in numeric:
        a = fresh.var()
        return t_fn(a, a, a)
    if op in compare:
        a = fresh.var()
        return t_fn(a, a, T_BOOL)
    if op in ("and", "or"):
        return t_fn(T_BOOL, T_BOOL, T_BOOL)
    raise TypeError(f"unknown binary operator: {op!r}")


# -- Literal types --

def _lit_type(v: object) -> Mono:
    if v is None:
        return T_UNIT
    if isinstance(v, bool):
        return T_BOOL
    if isinstance(v, int):
        return T_INT
    if isinstance(v, float):
        return T_FLOAT
    if isinstance(v, str):
        return T_STRING
    raise TypeError(f"unknown literal type: {v!r}")


# -- Pattern typing --

def infer_pat(
    pat: Pat, fresh: Fresh, env: "Env | None" = None,
) -> tuple[TPat, Mono, Env, Subst]:
    """Infer the type of a pattern and the bindings it introduces.

    Returns (typed_pattern, pattern_type, local_env, substitution).
    When env is provided, constructor patterns look up the constructor's type
    and unify sub-pattern types with the declared field types — this ensures
    pattern-bound variables carry concrete types (e.g. `n` in `Ok(n)` gets
    type Int when Ok : Int → Result(Int, String)).  A constructor env does not have
    is refused, and so is a wrong number of fields: the arm could never be chosen.
    """
    match pat:
        case PWild():
            t = fresh.var()
            return TPWild(t), t, {}, {}

        case PVar(name=n):
            t = fresh.var()
            return TPVar(n, t), t, {n: Scheme((), t)}, {}

        case PLit(value=v):
            t = _lit_type(v)
            return TPLit(v, t), t, {}, {}

        case PCon(name=n, args=args):
            typed_args: list[TPat] = []
            local: Env = {}
            s: Subst = {}

            if env is not None and n not in env:
                raise TypeError(f"unbound constructor in a pattern: {n!r}")

            if env is not None:
                # Instantiate the constructor type and extract field types.
                con_t = instantiate(fresh, env[n])
                field_types: list[Mono] = []
                con_result = con_t
                while isinstance(con_result, TFn):
                    field_types.append(con_result.param)
                    con_result = con_result.result

                if len(field_types) != len(args):
                    raise TypeError(
                        f"wrong number of fields in a pattern: {n} has "
                        f"{len(field_types)}, not {len(args)}")
                for ft, a in zip(field_types, args):
                    tp, pt, env2, s2 = infer_pat(a, fresh, env)
                    s3 = _unify_wrap(apply(compose(s2, s), pt),
                                     apply(compose(s2, s), ft), pat)
                    s = compose(s3, compose(s2, s))
                    typed_args.append(_apply_tpat(s, tp))
                    for k, sc in env2.items():
                        if k in local:
                            raise TypeError(f"repeated pattern variable: {k!r}")
                        local[k] = apply_scheme(s, sc)
                result_t = apply(s, con_result)
                local = {k: apply_scheme(s, sc) for k, sc in local.items()}
                return TPCon(n, tuple(typed_args), result_t), result_t, local, s

            # No env: nothing is known of the constructor.
            result_t = fresh.var()
            for a in args:
                tp, _t, env2, s2 = infer_pat(a, fresh, env)
                s = compose(s2, s)
                typed_args.append(tp)
                for k, sc in env2.items():
                    if k in local:
                        raise TypeError(f"repeated pattern variable: {k!r}")
                    local[k] = sc
            return TPCon(n, tuple(typed_args), result_t), result_t, local, s

        case PTuple(elems=elems):
            typed_elems: list[TPat] = []
            elem_types:  list[Mono] = []
            local = {}
            s = {}
            for e in elems:
                tp, t, env2, s2 = infer_pat(e, fresh, env)
                s = compose(s2, s)
                typed_elems.append(tp)
                elem_types.append(t)
                for k, sc in env2.items():
                    if k in local:
                        raise TypeError(f"repeated pattern variable: {k!r}")
                    local[k] = sc
            t = TTup(tuple(elem_types))
            return TPTuple(tuple(typed_elems), t), t, local, s


# -- Expression inference --

def infer(
    env: Env,
    tracked: Tracked,
    expr: Expr,
    fresh: Fresh,
    copy_types: frozenset[str],
) -> tuple[TExpr, Mono, Subst]:
    """Synthesise the type of expr.

    `tracked` maps locally-bound affine variable names to their use count.
    Only names in `tracked` are subject to the affine constraint.
    """
    match expr:

        case Lit(value=v):
            t = _lit_type(v)
            return TLit(v, t), t, {}

        case Var(name=n):
            if n not in env:
                raise TypeError(f"unbound variable: {n!r}")
            sc = env[n]
            t  = instantiate(fresh, sc)
            # Affine check: only for locally-tracked variables.
            if n in tracked:
                tracked[n] += 1
                if tracked[n] > 1:
                    raise AffineError(n)
            return XVar(n, t), t, {}

        case Con(name=n):
            if n not in env:
                raise TypeError(f"unbound constructor: {n!r}")
            t = instantiate(fresh, env[n])
            return XCon(n, t), t, {}

        case TupleExpr(elems=elems):
            typed_elems: list[TExpr] = []
            elem_types:  list[Mono]  = []
            s: Subst = {}
            for e in elems:
                te, t, s2 = infer(_apply_env(s, env), tracked, e, fresh, copy_types)
                s = compose(s2, s)
                typed_elems.append(te)
                elem_types.append(apply(s, t))
            tup_t = TTup(tuple(apply(s, et) for et in elem_types))
            return TTupleExpr(tuple(typed_elems), tup_t), tup_t, s

        case Apply(fn=fn, args=args):
            tf, fn_t, s = infer(env, tracked, fn, fresh, copy_types)
            # Allocate one type variable per argument
            arg_vars: list[TVar] = [fresh.var() for _ in args]
            result_v = fresh.var()
            # Build expected curried function type
            expected: Mono = result_v
            for av in reversed(arg_vars):
                expected = TFn(av, expected)
            s2 = _unify_wrap(apply(s, fn_t), expected, expr)
            s  = compose(s2, s)
            typed_args: list[TExpr] = []
            for av, arg in zip(arg_vars, args):
                ta, at, s3 = infer(_apply_env(s, env), tracked, arg, fresh, copy_types)
                s4 = _unify_wrap(apply(s, at), apply(s, av), expr)
                s  = compose(s4, compose(s3, s))
                typed_args.append(ta)
            final_t = apply(s, result_v)
            return XApply(tf, tuple(typed_args), final_t), final_t, s

        case BinOp(op=op, left=left, right=right):
            op_t = _binop_type(op, fresh)
            tl, lt, s1 = infer(env, tracked, left, fresh, copy_types)
            tr, rt, s2 = infer(_apply_env(s1, env), tracked, right, fresh, copy_types)
            s = compose(s2, s1)
            result_v = fresh.var()
            expected = TFn(apply(s, lt), TFn(apply(s, rt), result_v))
            s3 = _unify_wrap(apply(s, op_t), expected, expr)
            s  = compose(s3, s)
            t  = apply(s, result_v)
            return TBinOp(op, tl, tr, t), t, s

        case UnaryOp(op=op, operand=operand):
            te, t, s = infer(env, tracked, operand, fresh, copy_types)
            if op == "not":
                s2 = _unify_wrap(apply(s, t), T_BOOL, expr)
                s  = compose(s2, s)
                return TUnaryOp(op, te, T_BOOL), T_BOOL, s
            if op == "-":
                result_v = fresh.var()
                s = compose(_unify_wrap(apply(s, t), result_v, expr), s)
                rt = apply(s, result_v)
                return TUnaryOp(op, te, rt), rt, s
            raise TypeError(f"unknown unary operator: {op!r}")

        case LetExpr(name=n, ann=ann, value=val, body=body):
            tv, vt, s1 = infer(env, tracked, val, fresh, copy_types)
            vt2 = apply(s1, vt)
            if ann is not None:
                tve = {}
                ann_t = syntype_to_mono(ann, tve, fresh)
                s2 = _unify_wrap(vt2, ann_t, expr)
                s1 = compose(s2, s1)
                vt2 = apply(s1, ann_t)
            sc  = generalise(_apply_env(s1, env), vt2)
            env2 = {**env, n: sc}
            # If n was affine-tracked (an outer binding being shadowed),
            # the old binding is consumed; the new binding starts fresh.
            old_count = tracked.pop(n, None)
            if not is_copy(vt2, copy_types):
                tracked[n] = 0
            tb, bt, s3 = infer(env2, tracked, body, fresh, copy_types)
            # Clean up local tracking for n after body is done.
            if n in tracked:
                del tracked[n]
            if old_count is not None:
                tracked[n] = old_count   # restore outer binding's count
            s = compose(s3, s1)
            t = apply(s, bt)
            return TLetExpr(n, tv, tb, t), t, s

        case IfExpr(cond=cond, then_=then_, else_=else_):
            tc, ct, s1 = infer(env, tracked, cond, fresh, copy_types)
            s2 = _unify_wrap(apply(s1, ct), T_BOOL, expr)
            s  = compose(s2, s1)
            tt, tt_t, s3 = infer(_apply_env(s, env), tracked, then_, fresh, copy_types)
            s  = compose(s3, s)
            te, et_t, s4 = infer(_apply_env(s, env), tracked, else_, fresh, copy_types)
            s  = compose(s4, s)
            s5 = _unify_wrap(apply(s, tt_t), apply(s, et_t), expr)
            s  = compose(s5, s)
            t  = apply(s, tt_t)
            return TIfExpr(tc, tt, te, t), t, s

        case MatchExpr(scrutinee=scrut, arms=arms):
            ts, st, s = infer(env, tracked, scrut, fresh, copy_types)
            result_v  = fresh.var()
            typed_arms: list[tuple[TPat, TExpr]] = []
            for (pat, arm_body) in arms:
                tp, pt, pat_env, s_pat = infer_pat(pat, fresh, env)
                s = compose(s_pat, s)
                s2 = _unify_wrap(apply(s, st), apply(s, pt), expr)
                s  = compose(s2, s)
                arm_env = {**_apply_env(s, env),
                           **{k: apply_scheme(s, v) for k, v in pat_env.items()}}
                ta, at, s3 = infer(arm_env, tracked, arm_body, fresh, copy_types)
                s4 = _unify_wrap(apply(s3, apply(s, at)),
                                 apply(s3, apply(s, result_v)), expr)
                s  = compose(s4, compose(s3, s))
                typed_arms.append((tp, ta))
            t = apply(s, result_v)
            return TMatchExpr(ts, tuple(typed_arms), t), t, s

        case Lambda(params=params, body=body):
            param_types: list[tuple[str, Mono]] = []
            env2    = dict(env)
            tracked2 = dict(tracked)
            for p in params:
                pname = p.name if p.name != "_" else f"_anon_{id(p)}"
                pv: Mono = fresh.var()
                if p.ann is not None:
                    tve = {}
                    pv = syntype_to_mono(p.ann, tve, fresh)
                param_types.append((pname, pv))
                env2[pname] = Scheme((), pv)
                # Track affine lambda parameters.
                if not is_copy(pv, copy_types):
                    tracked2[pname] = 0
            tb, bt, s = infer(env2, tracked2, body, fresh, copy_types)
            fn_t: Mono = apply(s, bt)
            for _, pt in reversed(param_types):
                fn_t = TFn(apply(s, pt), fn_t)
            typed_params = tuple((nm, apply(s, pt)) for nm, pt in param_types)
            return TLambda(typed_params, tb, fn_t), fn_t, s


def _unify_wrap(a: Mono, b: Mono, ctx: object) -> Subst:
    try:
        return unify(a, b)
    except ty.UnifyError as e:
        raise TypeError(str(e)) from e


def _apply_env(s: Subst, env: Env) -> Env:
    return {k: apply_scheme(s, v) for k, v in env.items()}


def _apply_tpat(s: Subst, pat: TPat) -> TPat:
    match pat:
        case TPWild(typ=t):
            return TPWild(apply(s, t))
        case TPVar(name=n, typ=t):
            return TPVar(n, apply(s, t))
        case TPLit(value=v, typ=t):
            return TPLit(v, apply(s, t))
        case TPCon(name=n, args=args, typ=t):
            return TPCon(n, tuple(_apply_tpat(s, a) for a in args), apply(s, t))
        case TPTuple(elems=elems, typ=t):
            return TPTuple(tuple(_apply_tpat(s, e) for e in elems), apply(s, t))
        case _:
            return pat


def _apply_texpr(s: Subst, expr: TExpr) -> TExpr:
    """Apply substitution s to all type annotations in a typed expression tree."""
    match expr:
        case TLit(value=v, typ=t):
            return TLit(v, apply(s, t))
        case XVar(name=n, typ=t):
            return XVar(n, apply(s, t))
        case XCon(name=n, typ=t):
            return XCon(n, apply(s, t))
        case TTupleExpr(elems=elems, typ=t):
            return TTupleExpr(tuple(_apply_texpr(s, e) for e in elems), apply(s, t))
        case XApply(fn=fn, args=args, typ=t):
            return XApply(_apply_texpr(s, fn), tuple(_apply_texpr(s, a) for a in args), apply(s, t))
        case TBinOp(op=op, left=l, right=r, typ=t):
            return TBinOp(op, _apply_texpr(s, l), _apply_texpr(s, r), apply(s, t))
        case TUnaryOp(op=op, operand=o, typ=t):
            return TUnaryOp(op, _apply_texpr(s, o), apply(s, t))
        case TLetExpr(name=n, value=v, body=b, typ=t):
            return TLetExpr(n, _apply_texpr(s, v), _apply_texpr(s, b), apply(s, t))
        case TIfExpr(cond=c, then_=th, else_=el, typ=t):
            return TIfExpr(_apply_texpr(s, c), _apply_texpr(s, th), _apply_texpr(s, el), apply(s, t))
        case TMatchExpr(scrutinee=sc, arms=arms, typ=t):
            new_arms = tuple((_apply_tpat(s, p), _apply_texpr(s, b)) for p, b in arms)
            return TMatchExpr(_apply_texpr(s, sc), new_arms, apply(s, t))
        case TLambda(params=params, body=b, typ=t):
            new_params = tuple((n, apply(s, pt)) for n, pt in params)
            return TLambda(new_params, _apply_texpr(s, b), apply(s, t))
        case _:
            return expr


# -- Show-bound check --

def _show_satisfies(typ: ty.Mono, show_types: frozenset[str]) -> bool:
    """False if typ has no Show instance.

    A type variable is for the uses of the definition to settle: see _check_impls."""
    match typ:
        case TVar():
            return True
        case TCon(name=n):
            return n in show_types
        case TApp(head=h):
            return h in show_types
        case _:
            return False


def _check_show_bounds(expr: TExpr, show_types: frozenset[str]) -> None:
    """Walk a substitution-applied typed expression and raise TraitBoundError
    for any direct call `show(arg)` where arg's type lacks a Show instance.

    Where a local name is spelled `show`, a call to it is not a call to the machine's,
    and its own type says what it takes: those parts are passed over."""
    match expr:
        case XApply(fn=XVar(name="show"), args=args):
            if args and not _show_satisfies(args[0].typ, show_types):
                raise TraitBoundError("show", args[0].typ)
            for a in args:
                _check_show_bounds(a, show_types)
        case XApply(fn=fn_expr, args=args):
            _check_show_bounds(fn_expr, show_types)
            for a in args:
                _check_show_bounds(a, show_types)
        case TTupleExpr(elems=elems):
            for e in elems:
                _check_show_bounds(e, show_types)
        case TBinOp(left=l, right=r):
            _check_show_bounds(l, show_types)
            _check_show_bounds(r, show_types)
        case TUnaryOp(operand=o):
            _check_show_bounds(o, show_types)
        case TLetExpr(name=n, value=v, body=b):
            _check_show_bounds(v, show_types)
            if n != "show":
                _check_show_bounds(b, show_types)
        case TIfExpr(cond=c, then_=t, else_=e):
            _check_show_bounds(c, show_types)
            _check_show_bounds(t, show_types)
            _check_show_bounds(e, show_types)
        case TMatchExpr(scrutinee=s, arms=arms):
            _check_show_bounds(s, show_types)
            for pat, body in arms:
                if "show" not in _pattern_names(pat):
                    _check_show_bounds(body, show_types)
        case TLambda(params=params, body=b):
            if "show" not in dict(params):
                _check_show_bounds(b, show_types)
        case _:
            pass  # TLit, TVar, TCon — no sub-expressions


# -- Declaration checking --

def check_fn_decl(
    decl: FnDecl,
    env: Env,
    fresh: Fresh,
    copy_types: frozenset[str],
    show_types: frozenset[str] = frozenset(),
    promised: Mono | None = None,
) -> tuple[TFnDecl, Scheme]:
    """Type-check a function declaration.

    promised: for a method in an impl, the type its trait gives it.  Callers have been
    told that type and no other, so the body is checked at it, and must not settle a
    type variable the trait left open."""
    # Add the function's own name to scope for recursion (let-rec).
    #
    # A complete signature is a licence to recurse polymorphically.  Pass 1.5 has
    # already registered the annotated type; generalise it, so that each recursive
    # call instantiates it afresh.  Bound to a bare monotype var instead, every
    # recursive call would have to agree about one unknown — and a polymorphic
    # function that recurses on its own result could not be typed at all.
    rec_var = fresh.var()
    fully_annotated = (decl.return_type is not None
                       and all(p.ann is not None for p in decl.params))
    prior = env.get(decl.name)
    rec_sc: Scheme
    if fully_annotated and prior is not None:
        outer: Env = {k: v for k, v in env.items() if k != decl.name}
        rec_sc = generalise(outer, prior.body)
    else:
        rec_sc = Scheme((), rec_var)
    local_env: Env = {**env, decl.name: rec_sc}
    if promised is not None and prior is not None:
        # In an impl the name is the trait's method still.  A call to it need not come
        # back here: the argument's type says which impl is run.
        local_env[decl.name] = prior

    # Type parameters: collect unique lowercase names from annotations.
    tvar_env: dict[str, TVar] = {}

    param_types: list[tuple[str, Mono]] = []
    tracked: Tracked = {}
    rest = promised             # what the trait says of the parameters still to come
    s0: Subst = {}

    for p in decl.params:
        pv: Mono = fresh.var()
        if p.ann is not None:
            pv = syntype_to_mono(p.ann, tvar_env, fresh)
        if rest is not None:
            if not isinstance(rest, TFn):
                raise TypeError(f"in fn {decl.name}: more parameters than its trait "
                                f"gives it: {pretty(promised)}")
            s0 = compose(_unify_wrap(apply(s0, pv), apply(s0, rest.param), decl), s0)
            pv, rest = apply(s0, rest.param), rest.result
        pname = p.name if p.name != "_" else f"_anon_{id(p)}"
        param_types.append((pname, pv))
        local_env[pname] = Scheme((), pv)
        if not is_copy(pv, copy_types):
            tracked[pname] = 0

    if s0:
        local_env = _apply_env(s0, local_env)
    tbody, bt, s = infer(local_env, tracked, decl.body, fresh, copy_types)
    s = compose(s, s0)

    if rest is not None:
        s = compose(_unify_wrap(apply(s, bt), apply(s, rest), decl), s)
        bt = apply(s, bt)
    elif decl.return_type is not None:
        ret_tve: dict[str, TVar] = dict(tvar_env)
        ann_t = syntype_to_mono(decl.return_type, ret_tve, fresh)
        s2 = _unify_wrap(apply(s, bt), ann_t, decl)
        s  = compose(s2, s)
        bt = apply(s, ann_t)
    else:
        bt = apply(s, bt)

    fn_t: Mono = bt
    for _, pt in reversed(param_types):
        fn_t = TFn(apply(s, pt), fn_t)
    fn_t = apply(s, fn_t)

    # Unify rec_var with the inferred function type.
    s2 = _unify_wrap(apply(s, rec_var), fn_t, decl)
    s  = compose(s2, s)
    fn_t = apply(s, fn_t)

    if promised is not None:
        # Still as general as promised: every open variable is a variable yet, and no
        # two of them have become one.
        open_ = [apply(s, TVar(i)) for i in sorted(free_vars(promised))]
        if (not all(isinstance(t, TVar) for t in open_)
                or len(set(open_)) != len(open_)):
            raise TypeError(f"in fn {decl.name}: its trait promises {pretty(promised)}, "
                            f"but it is only {pretty(fn_t)}")

    sc = generalise(_apply_env(s, env), fn_t)
    typed_params = tuple((nm, apply(s, pt)) for nm, pt in param_types)
    tbody = _apply_texpr(s, tbody)
    if show_types and "show" not in dict(typed_params):
        _check_show_bounds(tbody, show_types)
    return TFnDecl(decl.name, typed_params, tbody, sc, decl.exported), sc


def check_let_decl(
    decl: LetDecl,
    env: Env,
    fresh: Fresh,
    copy_types: frozenset[str],
    show_types: frozenset[str] = frozenset(),
) -> tuple[TLetDecl, Scheme]:
    tracked: Tracked = {}
    tv, t, s = infer(env, tracked, decl.value, fresh, copy_types)
    t = apply(s, t)
    if decl.ann is not None:
        tve: dict[str, TVar] = {}
        ann_t = syntype_to_mono(decl.ann, tve, fresh)
        s2 = _unify_wrap(t, ann_t, decl)
        s  = compose(s2, s)
        t  = apply(s, ann_t)
    sc = generalise(_apply_env(s, env), t)
    tv = _apply_texpr(s, tv)
    if show_types:
        _check_show_bounds(tv, show_types)
    return TLetDecl(decl.name, tv, sc, decl.exported), sc


def _register_type_decl(
    decl: TypeDecl,
    env: Env,
    fresh: Fresh,
    copy_types: frozenset[str],
) -> frozenset[str]:
    """Register constructor schemes for an ADT. Returns updated copy_types."""
    if not isinstance(decl.body, tuple):
        return copy_types   # type alias

    # Allocate one TVar per declared type parameter, shared across all constructors.
    param_vars: dict[str, TVar] = {p: fresh.var() for p in decl.params}
    qs = tuple(v.id for v in param_vars.values())

    # Build the result type: T or T(α, β, …)
    if decl.params:
        result_t: Mono = TApp(decl.name, tuple(param_vars[p] for p in decl.params))
    else:
        result_t = TCon(decl.name)

    for v in decl.body:
        if not v.payload:
            con_t: Mono = result_t
        else:
            # Use a shared tvar_env seeded with the type parameters so all
            # occurrences of the same type variable name resolve to the same TVar.
            tve: dict[str, TVar] = dict(param_vars)
            field_monos = tuple(syntype_to_mono(f, tve, fresh) for f in v.payload)
            for n in tve:
                if n not in param_vars:
                    # A value of the type would not say what is in it.
                    raise TypeError(f"constructor {v.name} has a type variable that "
                                    f"type {decl.name} does not declare: {n!r}")
            con_t = result_t
            for fm in reversed(field_monos):
                con_t = TFn(fm, con_t)

        all_qs = tuple(sorted(free_vars(con_t)))
        env[v.name] = Scheme(all_qs, con_t)

    return copy_types


# -- Impl check --

# A use of a method: its name, and the type it is used at.  An operator such as `<` or
# `+` is kept as one too, since the machine has it for a few types only.
Use = tuple[str, Mono]

# The types the machine has each operator for.  `==` and `!=` are not here: they compare
# anything but functions.
_OPERATES_ON: dict[str, tuple[Mono, ...]] = {
    **dict.fromkeys(("<", "<=", ">", ">=", "+"), (T_INT, T_FLOAT, T_STRING)),
    **dict.fromkeys(("-", "*", "/", "unary -"), (T_INT, T_FLOAT)),
}

# The types that can be shown without an impl of Show.
_SHOWN: tuple[Mono, ...] = (T_INT, T_FLOAT, T_BOOL, T_STRING)

# What a definition asks of the types it is used at: its own type, and the uses of
# methods in it that wait for one of its type variables.  A function goes by its name,
# a method in an impl by its name and the type the machine files it under.
Needs = dict[str | tuple[str, str], tuple[Mono, frozenset[Use]]]

# A type variable nothing outside a definition can settle.
_NOBODYS = TVar(-1)

# Uses at types nested deeper than this are not followed.  Only a function that calls
# itself at an ever larger type gets there.
_NEED_DEPTH = 12


def _dispatch_name(t: Mono) -> str:
    """The name the machine looks an impl up by, for an argument of type t."""
    match t:
        case TCon(name=n) if n != "IO":
            return n
        case TApp(head=h):
            return h
        case _:
            return "?"


def _depth(t: Mono) -> int:
    match t:
        case TApp(args=parts) | TTup(elems=parts):
            return 1 + max(map(_depth, parts), default=0)
        case TFn(param=p, result=r):
            return max(1 + _depth(p), _depth(r))
        case _:
            return 0


def _fits(general: Mono, t: Mono, sub: Subst) -> bool | None:
    """Is t an instance of general?  None if that hangs on a type variable in t.

    What general's variables stand for is put in sub.  The two may be numbered by
    different supplies, so nothing here may take a variable of one for the other's."""
    match general, t:
        case TVar(id=i), _:
            if i not in sub:
                sub[i] = t
                return True
            return True if sub[i] == t else (
                None if free_vars(sub[i]) or free_vars(t) else False)
        case _, TVar():
            return None
        case TCon(), TCon():
            return general == t
        case TApp(head=g, args=gs), TApp(head=h, args=ts) if g == h:
            pairs = list(zip(gs, ts))
        case TTup(elems=gs), TTup(elems=ts) if len(gs) == len(ts):
            pairs = list(zip(gs, ts))
        case TFn(), TFn():
            pairs = [(general.param, t.param), (general.result, t.result)]
        case _:
            return False
    found = [_fits(g, u, sub) for g, u in pairs]
    return False if False in found else None if None in found else True


def _at(t: Mono, sub: Subst) -> Mono:
    """t with its variables replaced, once, by what sub has for them."""
    match t:
        case TVar(id=i):
            return sub.get(i, _NOBODYS)
        case TApp(head=h, args=args):
            return TApp(h, tuple(_at(a, sub) for a in args))
        case TFn(param=p, result=r):
            return TFn(_at(p, sub), _at(r, sub))
        case TTup(elems=elems):
            return TTup(tuple(_at(e, sub) for e in elems))
        case _:
            return t


def _open_uses(
    use: Use, needs: Needs, owners: Owners, copies: Copies, seen: set[Use]
) -> frozenset[Use]:
    """Raise TypeError if the machine would find nothing to run for this use of a method.

    Returns the uses that cannot be told yet, since they wait for a type variable."""
    method, t = use
    if method.startswith(_COPIED):
        return _open_copies(use, copies.types)
    if method in _OPERATES_ON and isinstance(t, TFn):
        if isinstance(t.param, TVar):
            return frozenset({use})
        if t.param not in _OPERATES_ON[method]:
            raise TypeError(f"{method} is not defined on {pretty(t.param)}")
        return frozenset()
    if use in seen or not isinstance(t, TFn) or _depth(t) > _NEED_DEPTH:
        return frozenset()
    seen.add(use)
    if isinstance(t.param, TVar):
        return frozenset({use})
    name = _dispatch_name(t.param)
    impl = needs.get((method, name))
    fits: bool | None = impl is not None
    if impl is not None and name == "?" and isinstance(impl[0], TFn):
        # Tuples and functions share this name, whatever is in them.
        fits = _fits(impl[0].param, t.param, {})
    if fits is None:
        return frozenset({use})
    if impl is None or not fits:
        if method == "show":
            if t.param in _SHOWN:
                return frozenset()
            raise TypeError(f"no Show instance for {pretty(t.param)}")
        trait = owners[method]
        assert trait is not None
        raise TypeError(f"no impl of {trait.name} for {pretty(t.param)} "
                        f"gives a method {method}")
    uses = _uses_at(impl, t, needs, owners, copies, seen)
    if isinstance(impl[0], TFn):
        # What it gives back can be the impl's own choice, if the trait has a parameter
        # for it, and the call was typed without knowing which impl it gets.
        gives = _fits(impl[0].result, t.result, {})
        if gives is None:
            return uses | {use}
        if not gives:
            raise TypeError(f"{method} for {pretty(t.param)} is "
                            f"{pretty(impl[0])}, not {pretty(t)}")
    return uses


def _uses_at(
    need: tuple[Mono, frozenset[Use]], t: Mono,
    needs: Needs, owners: Owners, copies: Copies, seen: set[Use],
) -> frozenset[Use]:
    """The open uses of methods in a definition, when it is used at type t."""
    general, uses = need
    if not uses:
        return uses
    sub: Subst = {}
    _fits(general, t, sub)
    return frozenset().union(*(
        _open_uses((m, _at(u, sub)), needs, owners, copies, seen) for m, u in uses))


def _pattern_names(pat: TPat) -> set[str]:
    match pat:
        case TPVar(name=n):
            return {n}
        case TPCon(args=parts) | TPTuple(elems=parts):
            return set().union(*map(_pattern_names, parts))
        case _:
            return set()


# -- Copy needs --
#
# A value that is not Copy may be used at most once.  Three things ask that a type be
# Copy, and each is a Use like that of a method, so that a type variable in it waits for
# the types the definition is used at:
#
#   a name that is used more than once;
#   a name that a lambda captures, since the lambda can be called again;
#   an argument of a call that gives back a function, which can hold on to it.
#
# The last hangs on two types, and is kept as argument -> result.  It is not asked of
# k(io)(1), where nothing but the next call ever has the function that holds io.
#
# Of an `if` only one branch is run, and of a `match` only one arm, so here the branch
# with the most uses counts.  `infer` is stricter with a parameter or a `let` whose type
# is known from the start: it adds the branches up.

_COPIED = "copy "             # no method has a space in its name
_HELD   = _COPIED + "held"

# How many times a name is used, and whether a lambda captures it.
Counts = dict[str, tuple[int, bool]]


@dataclass
class Copies:
    types: frozenset[str]     # the types that are Copy
    # What the node with this id asks to be Copy.
    at: dict[int, frozenset[Use]] = field(default_factory=dict)


def _copied(names: Iterable[tuple[str, Mono]], counts: Counts) -> frozenset[Use]:
    """What is asked of the types of the names bound here.  They are taken out of counts."""
    out: set[Use] = set()
    for n, t in names:
        count, captured = counts.pop(n, (0, False))
        if captured:
            out.add((f"{_COPIED}'{n}' captured by a lambda", t))
        elif count > 1:
            out.add((f"{_COPIED}'{n}' used more than once", t))
    return frozenset(out)


def _pattern_types(pat: TPat) -> list[tuple[str, Mono]]:
    match pat:
        case TPVar(name=n, typ=t):
            return [(n, t)]
        case TPCon(args=parts) | TPTuple(elems=parts):
            return [b for p in parts for b in _pattern_types(p)]
        case _:
            return []


def _count_uses(expr: TExpr, copies: Copies) -> Counts:
    """The uses in expr of names from outside it.  What it asks of types goes to copies."""
    def both(a: Counts, b: Counts) -> Counts:
        if len(a) < len(b):
            a, b = b, a
        for n, (count, captured) in b.items():
            m, c = a.get(n, (0, False))
            a[n] = (m + count, c or captured)
        return a

    def either(a: Counts, b: Counts) -> Counts:
        for n, (count, captured) in b.items():
            m, c = a.get(n, (0, False))
            a[n] = (max(m, count), c or captured)
        return a

    def every(es: Iterable[TExpr]) -> Counts:
        counts: Counts = {}
        for e in es:
            counts = both(counts, _count_uses(e, copies))
        return counts

    match expr:
        case XVar(name=n):
            return {n: (1, False)}
        case XApply(typ=t):
            fn: TExpr = expr
            args: list[TExpr] = []
            while isinstance(fn, XApply):
                args += fn.args
                fn = fn.fn
            if isinstance(t, (TFn, TVar)):
                copies.at[id(expr)] = frozenset((_HELD, TFn(a.typ, t)) for a in args)
            return every([fn, *args])
        case TTupleExpr(elems=elems):
            return every(elems)
        case TBinOp(left=l, right=r):
            return every((l, r))
        case TUnaryOp(operand=o):
            return _count_uses(o, copies)
        case TLetExpr(name=n, value=v, body=b):
            counts = _count_uses(b, copies)
            copies.at[id(expr)] = _copied([(n, v.typ)], counts)
            return both(counts, _count_uses(v, copies))
        case TIfExpr(cond=c, then_=t, else_=e):
            return both(_count_uses(c, copies),
                        either(_count_uses(t, copies), _count_uses(e, copies)))
        case TMatchExpr(scrutinee=s, arms=arms):
            most: Counts = {}
            asked: frozenset[Use] = frozenset()
            for pat, b in arms:
                counts = _count_uses(b, copies)
                asked |= _copied(_pattern_types(pat), counts)
                most = either(most, counts)
            copies.at[id(expr)] = asked
            return both(_count_uses(s, copies), most)
        case TLambda(params=params, body=b):
            counts = _count_uses(b, copies)
            copies.at[id(expr)] = _copied(params, counts)
            return {n: (count, True) for n, (count, _) in counts.items()}
        case _:
            return {}


def _copy_parts(t: Mono, copy_types: frozenset[str]) -> set[Mono]:
    """The parts of t that must be Copy for t to be, and are not or cannot be told yet."""
    match t:
        case TVar(id=i):
            return {t} if i >= 0 else set()
        case TCon(name=n):
            return set() if n in copy_types else {t}
        case TApp(head=h, args=parts):
            own: set[Mono] = set() if h in copy_types else {TCon(h)}
            return own.union(*(_copy_parts(a, copy_types) for a in parts))
        case TTup(elems=parts):
            return set().union(*(_copy_parts(a, copy_types) for a in parts))
        case _:
            return set()


def _open_copies(use: Use, copy_types: frozenset[str]) -> frozenset[Use]:
    """Raise AffineError if this use asks a type to be Copy that is not.

    Returns what cannot be told yet, about one type variable at a time."""
    what, t = use
    if what == _HELD and isinstance(t, TFn):
        if isinstance(t.result, TVar) and t.result.id >= 0:
            return frozenset(
                (_HELD, TFn(p, t.result)) for p in _copy_parts(t.param, copy_types))
        if not isinstance(t.result, TFn):
            return frozenset()
        what, t = f"{_COPIED}an argument held by a function", t.param
    out: set[Use] = set()
    for p in _copy_parts(t, copy_types):
        if not isinstance(p, TVar):
            how = what.removeprefix(_COPIED)
            raise AffineError(how, f"{how}, but {pretty(p)} is not Copy")
        out.add((what, p))
    return frozenset(out)


def _refuse_copies(
    decls: list[ImplDecl], types: dict[str, TypeDecl], copy_types: frozenset[str]
) -> None:
    """Raise TypeError for an impl of Copy for a type with a field that is not Copy.

    A field whose type is a parameter is Copy when the argument is, and is_copy asks
    that of every argument."""
    for d in decls:
        name = _for_type_name(d)
        if d.trait_name != "Copy" or name in BUILTIN_COPY or name == "List":
            continue
        body = types[name].body if name in types else None
        if name == "IO" or name not in types and name != "Result":
            raise TypeError(f"impl Copy for {name}: it cannot be Copy")
        for v in body if isinstance(body, tuple) else ():
            for f in v.payload:
                for p in _copy_parts(syntype_to_mono(f, {}, Fresh()), copy_types):
                    if not isinstance(p, TVar):
                        raise TypeError(f"impl Copy for {name}: {v.name} has a field "
                                        f"of type {pretty(p)}, which is not Copy")


def _impl_uses(
    expr: TExpr,
    local: dict[str, tuple[Mono, frozenset[Use]]],
    needs: Needs,
    owners: Owners,
    copies: Copies,
) -> frozenset[Use]:
    """The open uses of methods in a substitution-applied typed expression.

    Every mention of a method counts, not only a call: once it has been passed on as a
    value, nothing tells it from another function.
    local: the names bound inside the declaration, which hide the global ones."""
    def walk(e: TExpr) -> frozenset[Use]:
        return _impl_uses(e, local, needs, owners, copies)

    def asked(e: TExpr) -> frozenset[Use]:
        return frozenset().union(*(
            _open_copies(u, copies.types) for u in copies.at.get(id(e), ())))

    def hiding(names: set[str], e: TExpr) -> frozenset[Use]:
        hidden = dict.fromkeys(names, (_NOBODYS, frozenset()))
        return _impl_uses(e, {**local, **hidden}, needs, owners, copies)

    match expr:
        case XVar(name=n, typ=t):
            try:
                if n in local:
                    return _uses_at(local[n], t, needs, owners, copies, set())
                if owners.get(n) is not None:
                    return _open_uses((n, t), needs, owners, copies, set())
                if n in needs:
                    return _uses_at(needs[n], t, needs, owners, copies, set())
            except AffineError as err:
                raise AffineError(n, f"{n} is used at {pretty(t)}: {err}") from None
            return frozenset()
        case XApply(fn=f, args=args):
            return asked(expr) | walk(f).union(*map(walk, args))
        case TTupleExpr(elems=elems):
            return frozenset().union(*map(walk, elems))
        case TBinOp(op=op, left=l, right=r, typ=e_typ):
            uses = walk(l) | walk(r)
            if op in _OPERATES_ON:
                uses |= _open_uses((op, TFn(l.typ, e_typ)), needs, owners, copies, set())
            return uses
        case TUnaryOp(op="-", operand=o, typ=e_typ):
            return walk(o) | _open_uses(
                ("unary -", TFn(o.typ, e_typ)), needs, owners, copies, set())
        case TUnaryOp(operand=o):
            return walk(o)
        case TLetExpr(name=n, value=v, body=b):
            uses = walk(v)
            return asked(expr) | uses | _impl_uses(
                b, {**local, n: (v.typ, uses)}, needs, owners, copies)
        case TIfExpr(cond=c, then_=t, else_=e):
            return walk(c) | walk(t) | walk(e)
        case TMatchExpr(scrutinee=s, arms=arms):
            return asked(expr) | walk(s).union(*(hiding(_pattern_names(p), b) for p, b in arms))
        case TLambda(params=params, body=b):
            return asked(expr) | hiding({n for n, _ in params}, b)
        case _:
            return frozenset()


def _check_impls(
    decls: list[TDecl], needs: Needs, owners: Owners, copy_types: frozenset[str]
) -> None:
    """Raise TypeError where a method is used at a type that has no impl of it, or an
    operator at a type the machine does not have it for.  Raise AffineError where a
    value that is not Copy may be used more than once.

    needs: what the imported definitions ask for; those of decls are added to it.
    An impl may stand anywhere in the file, and a function ask for something only
    because of one further down, so this comes last and goes on until nothing is new."""
    defs: list[tuple[str | tuple[str, str], str, TFnDecl | TLetDecl]] = []
    for d in decls:
        if isinstance(d, TImplDecl):
            where = f"in impl {d.trait_name} for {d.for_type}, "
            defs += [((m.name, d.for_type), where, m) for m in d.methods]
        elif isinstance(d, (TFnDecl, TLetDecl)):
            defs.append((d.name, "in ", d))
    copies = Copies(copy_types)
    of_params: dict[int, frozenset[Use]] = {}
    for key, _, d in defs:
        needs[key] = (d.scheme.body, frozenset())
        if isinstance(d, TLetDecl):
            _count_uses(d.value, copies)
        else:
            of_params[id(d)] = _copied(d.params, _count_uses(d.body, copies))

    changed = True
    while changed:
        changed = False
        for key, where, d in defs:
            local: dict[str, tuple[Mono, frozenset[Use]]] = {}
            body = d.value if isinstance(d, TLetDecl) else d.body
            if isinstance(d, TFnDecl):
                local = {n: (_NOBODYS, frozenset()) for n, _ in d.params}
            try:
                uses = _impl_uses(body, local, needs, owners, copies).union(*(
                    _open_copies(u, copy_types) for u in of_params.get(id(d), ())))
            except (TypeError, AffineError) as e:
                kind = "let" if isinstance(d, TLetDecl) else "fn"
                msg = f"{where}{kind} {d.name}: {e}"
                raise (TypeError(msg) if isinstance(e, TypeError)
                       else AffineError(d.name, msg)) from None
            if needs[key][0] == d.scheme.body and not uses <= needs[key][1]:
                needs[key] = (d.scheme.body, needs[key][1] | uses)
                changed = True


# -- Order check --

# The name of something at top level, the type it is mentioned at, and whether it may be
# run there and then, or is only put somewhere.
Mention = tuple[str, Mono, bool]


def _mentions(
    expr: TExpr, local: dict[str, tuple[Mono, frozenset[Mention]]], runs: bool
) -> frozenset[Mention]:
    """The names from outside expr that evaluating it looks up, now or later.

    runs: whether the value of expr may be called straight away.  It is not if it only
    ends up in a constructor, in a tuple or as the value of the whole declaration.
    local: the names bound inside, as in _impl_uses."""
    def walk(e: TExpr) -> frozenset[Mention]:
        return _mentions(e, local, True)

    def hiding(names: set[str], e: TExpr, runs: bool) -> frozenset[Mention]:
        hidden = dict.fromkeys(names, (_NOBODYS, frozenset()))
        return _mentions(e, {**local, **hidden}, runs)

    match expr:
        case XVar(name=n, typ=t) if n in local:
            general, inner = local[n]
            sub: Subst = {}
            if inner:
                _fits(general, t, sub)
            return frozenset((m, _at(u, sub), r) for m, u, r in inner)
        case XVar(name=n, typ=t):
            return frozenset({(n, t, runs)})
        case XApply(fn=XCon(), args=args) | TTupleExpr(elems=args):
            return frozenset().union(*(_mentions(a, local, runs) for a in args))
        case XApply(fn=f, args=args):
            return walk(f).union(*map(walk, args))
        case TBinOp(left=l, right=r):
            return walk(l) | walk(r)
        case TUnaryOp(operand=o):
            return walk(o)
        case TLetExpr(name=n, value=v, body=b):
            bound = walk(v)
            return bound | _mentions(b, {**local, n: (v.typ, bound)}, runs)
        case TIfExpr(cond=c, then_=t, else_=e):
            return walk(c) | _mentions(t, local, runs) | _mentions(e, local, runs)
        case TMatchExpr(scrutinee=s, arms=arms):
            return walk(s).union(
                *(hiding(_pattern_names(p), b, runs) for p, b in arms))
        case TLambda(params=params, body=b):
            inside = hiding({n for n, _ in params}, b, True)
            return inside if runs else frozenset((n, t, False) for n, t, _ in inside)
        case _:
            return frozenset()


def _check_order(
    decls: list[TDecl], ready: set[str | tuple[str, str]], owners: Owners
) -> None:
    """Raise TypeError where a top-level let needs something declared further down.

    A function runs when it is called, and may use the whole file.  The value of a let
    is worked out where the let stands, when the machine has read no further.  So it may
    only use what stands above it, and only call functions of which the same is true.
    A let that is a function itself is like any other function.

    A method has no name in the machine until it has an impl.  One without any is an
    error where a let needs it, and where main does, which runs last of all.

    Both branches of an `if` count, and every arm of a `match`.
    ready: what is there before the first of decls; methods are named as in Needs."""
    coming: set[str | tuple[str, str]] = set()
    for d in decls:
        if isinstance(d, TImplDecl):
            coming.update((m.name, d.for_type) for m in d.methods)
        elif isinstance(d, (TFnDecl, TLetDecl)):
            coming.add(d.name)

    ready = set(ready)
    above: dict[str | tuple[str, str], TFnDecl | TLetDecl] = {}
    found: dict[int, frozenset[Mention]] = {}

    def mentioned(d: TFnDecl | TLetDecl) -> frozenset[Mention]:
        if id(d) not in found:
            if isinstance(d, TLetDecl):
                found[id(d)] = _mentions(d.value, {}, False)
            else:
                hidden = dict.fromkeys(
                    (n for n, _ in d.params), (_NOBODYS, frozenset()))
                found[id(d)] = _mentions(d.body, hidden, True)
        return found[id(d)]

    def check(start: TFnDecl | TLetDecl) -> None:
        kind = "let" if isinstance(start, TLetDecl) else "fn"
        todo = list(mentioned(start))
        seen: set[tuple[str | tuple[str, str], Mono]] = set()
        while todo:
            name, t, runs = todo.pop()
            key: str | tuple[str, str] = name
            what = f"{name}, which is declared"
            if owners.get(name) is not None:
                if not isinstance(t, TFn) or isinstance(t.param, TVar):
                    # At no type yet.  The name itself is there from the first impl on.
                    later = sorted(
                        k for k in coming if isinstance(k, tuple) and k[0] == name)
                    if name == "show" or any(
                        isinstance(k, tuple) and k[0] == name for k in ready
                    ):
                        continue
                    if not later:
                        raise TypeError(f"in {kind} {start.name}: it needs {name}, "
                                        f"a method that has no impl")
                    key = later[0]
                else:
                    key = (name, _dispatch_name(t.param))
                what = f"{name} for {key[1]}, which has its impl"
            if key not in ready and key in coming:
                raise TypeError(
                    f"in {kind} {start.name}: its value needs {what} further down")
            d = above.get(key)
            if d is None or not runs or (key, t) in seen or _depth(t) > _NEED_DEPTH:
                continue
            seen.add((key, t))
            sub: Subst = {}
            _fits(d.scheme.body, t, sub)
            todo += [(n, _at(u, sub), True) for n, u, _ in mentioned(d)]

    for d in decls:
        if isinstance(d, TImplDecl):
            for m in d.methods:
                above[(m.name, d.for_type)] = m
                ready.add((m.name, d.for_type))
        elif isinstance(d, (TFnDecl, TLetDecl)):
            if isinstance(d, TLetDecl) and not isinstance(d.value, TLambda):
                check(d)
            above[d.name] = d
            ready.add(d.name)
    main = above.get("main")
    if main is not None:
        check(main)


# -- Top-level entry point --

def _initial_env() -> tuple[Env, frozenset[str]]:
    fresh = Fresh()
    a = fresh.var()
    b = fresh.var()

    env: Env = {
        # IO threading
        "print": Scheme((), TFn(T_IO, TFn(T_STRING, T_IO))),
        "read":  Scheme((), TFn(T_IO, TTup((T_IO, T_STRING)))),
        "read_all": Scheme((), TFn(T_IO, TTup((T_IO, T_STRING)))),
        # Polymorphic show (∀a. a -> String); bounds checked with traits in Phase 4
        "show":  Scheme((a.id,), TFn(a, T_STRING)),
        # Conversions
        "int_to_float":    Scheme((), TFn(T_INT,   T_FLOAT)),
        "float_to_int":    Scheme((), TFn(T_FLOAT, T_INT)),
        "float_to_bits":   Scheme((), TFn(T_FLOAT, T_INT)),
        "int_to_string":   Scheme((), TFn(T_INT,   T_STRING)),
        "float_to_string": Scheme((), TFn(T_FLOAT, T_STRING)),
        # Math / string built-ins
        "int_abs":         Scheme((), TFn(T_INT,    T_INT)),
        "min":             Scheme((), t_fn(T_INT, T_INT, T_INT)),
        "max":             Scheme((), t_fn(T_INT, T_INT, T_INT)),
        "float_abs":       Scheme((), TFn(T_FLOAT,  T_FLOAT)),
        "float_sqrt":      Scheme((), TFn(T_FLOAT,  T_FLOAT)),
        "float_floor":     Scheme((), TFn(T_FLOAT,  T_FLOAT)),
        "float_ceil":      Scheme((), TFn(T_FLOAT,  T_FLOAT)),
        "string_length":   Scheme((), TFn(T_STRING, T_INT)),
        # String decomposition (for self-hosting): index/slice/build/parse.
        # Indices and codepoints are Int; String is Copy (see BUILTIN_COPY), so
        # the source text may be indexed non-linearly.
        "string_index":    Scheme((), t_fn(T_STRING, T_INT, T_INT)),
        "string_slice":    Scheme((), t_fn(T_STRING, T_INT, T_INT, T_STRING)),
        "char_to_string":  Scheme((), TFn(T_INT, T_STRING)),
        "string_to_int":   Scheme((), TFn(T_STRING, t_result(T_INT, T_STRING))),
        "string_to_float": Scheme((), TFn(T_STRING, t_result(T_FLOAT, T_STRING))),
        # List constructors (also registered when list type is declared)
        "Nil":  Scheme((a.id,), t_list(a)),
        "Cons": Scheme((a.id,), TFn(a, TFn(t_list(a), t_list(a)))),
        # Result constructors
        "Ok":  Scheme((a.id, b.id), TFn(a, t_result(a, b))),
        "Err": Scheme((a.id, b.id), TFn(b, t_result(a, b))),
        # Bool
        "True":  Scheme((), T_BOOL),
        "False": Scheme((), T_BOOL),
    }
    copy_types: frozenset[str] = BUILTIN_COPY | frozenset({"List"})
    return env, copy_types


# What each global name stands for: the trait it is a method of, or None for a function.
Owners = dict[str, TraitDecl | None]


def _claim_function(decl: FnDecl | LetDecl, owners: Owners) -> None:
    """Record a top-level name as a function's, which no trait may have for a method."""
    owner = owners.get(decl.name)
    if owner is not None:
        kind = "fn" if isinstance(decl, FnDecl) else "let"
        raise TypeError(
            f"in {kind} {decl.name}: the name already belongs to a method of "
            f"trait {owner.name}"
        )
    owners[decl.name] = None


def _claim_methods(decl: TraitDecl, owners: Owners) -> None:
    """Record decl as the owner of its method names, which nobody else may own.

    The machine finds an impl by the method's name and the type of its argument, never
    by the trait.  With two traits behind one name, the type a call is checked at could
    be the one trait's and the code it runs the other's.  A function with a method's name
    is no better.  Declaring the very same trait again is harmless.
    """
    own: set[str] = set()
    for m in decl.methods:
        owner = owners.get(m.name)
        if m.name in own:
            raise TypeError(f"in trait {decl.name}: method {m.name} is declared twice")
        if m.name in owners and owner is None:
            raise TypeError(
                f"in trait {decl.name}: method {m.name} has the name of a function"
            )
        if owner is not None and (
            (owner.name, owner.params, owner.methods)
            != (decl.name, decl.params, decl.methods)
        ):
            raise TypeError(
                f"in trait {decl.name}: method {m.name} already belongs to "
                f"trait {owner.name}"
            )
        own.add(m.name)
        owners[m.name] = decl


def _claim_impl(
    trait: str, type_name: str, methods: "tuple[FnDecl | TFnDecl, ...]",
    impls: set[str | tuple[str, str]],
) -> None:
    """Record the methods of an impl in impls, which may not have them already.

    The machine keeps one impl of a method for each name of a type, the last it has come
    to.  A let between two of them would run the first, and everything else the second.
    The name says no more than _dispatch_name does: Box(Int) and Box(Float) are both Box.
    """
    for m in methods:
        if (m.name, type_name) in impls:
            what = "a tuple, a function or IO" if type_name == "?" else type_name
            raise TypeError(f"in impl {trait}: method {m.name} already "
                            f"has an impl for {what}")
        impls.add((m.name, type_name))


def _refuse_shared_types(
    program: Program, source_file: str | None, loaded: "dict[str, Module | None]"
) -> None:
    """Refuse a type or constructor of program that a module in loaded declares too.

    The machine knows a value by its constructor's name, and an impl by its type's.  The
    module may be program itself, when something it imports imports it: that is one type.
    """
    def names(p: Program) -> list[tuple[str, str]]:
        types = [d for d in p.decls if isinstance(d, TypeDecl)]
        return [("type", d.name) for d in types] + [
            ("constructor", v.name)
            for d in types if isinstance(d.body, tuple) for v in d.body]

    path = str(pathlib.Path(source_file or "").resolve())
    theirs = {key: m.program.module for other, m in loaded.items()
              if m is not None and other != path for key in names(m.program)}
    for kind, name in names(program):
        if (kind, name) in theirs:
            raise TypeError(f"{kind} {name} is declared in both module "
                            f"{theirs[kind, name]} and module {program.module}")


def _refuse_builtin_types(program: Program, env: Env) -> None:
    """Refuse a type or constructor of program that has the name of a builtin one but is
    another.

    The machine has one constructor for a name, and string_to_int gives the builtin
    Result whatever the program declares, as `if` asks for the builtin Bool.  Many a
    program declares List and Result itself, and that is no matter: they are the same.

    A constructor of a type with a name of its own only has to take as many fields.  The
    machine finds an arm by the constructor's name, so a pattern alone is never wrong.
    But True and False are to the machine the builtin ones, always."""
    builtin = {n: sc.body for n, sc in _initial_env()[0].items() if n[0].isupper()}

    def made(t: Mono) -> tuple[str, int]:
        """The type a constructor of type t makes, and how many fields it takes."""
        n = 0
        while isinstance(t, TFn):
            t, n = t.result, n + 1
        return _dispatch_name(t), n

    makers: dict[str, set[str]] = {}
    for n, t in builtin.items():
        makers.setdefault(made(t)[0], set()).add(n)

    for d in program.decls:
        if not isinstance(d, TypeDecl):
            continue
        variants = d.body if isinstance(d.body, tuple) else ()
        if d.name in makers and not (
                d.name != "Bool"
                and {v.name for v in variants} == makers[d.name]
                and all(_fits(builtin[v.name], env[v.name].body, {}) and
                        _fits(env[v.name].body, builtin[v.name], {}) for v in variants)):
            raise TypeError(f"type {d.name} of module {program.module} is not the "
                            f"builtin one")
        for v in variants:
            if v.name in builtin and (
                    v.name in ("True", "False")
                    or len(v.payload) != made(builtin[v.name])[1]):
                raise TypeError(f"constructor {v.name} of module {program.module} is "
                                f"not the builtin one")


def _register_trait_decl(decl: TraitDecl, env: Env, fresh: Fresh) -> None:
    """Register trait method signatures as polymorphic in the env.

    Phase 4 simplification: methods are registered as unconstrained polymorphic
    functions so type checking proceeds.  That each use has an impl to run is
    checked afterwards, by _check_impls.
    Dispatch at runtime is handled by the CEK machine.
    """
    tve: dict[str, TVar] = {p: fresh.var() for p in decl.params}
    for method in decl.methods:
        method_t = syntype_to_mono(method.typ, tve, fresh)
        qs = tuple(sorted(free_vars(method_t)))
        env[method.name] = Scheme(qs, method_t)


# The traits nobody has to declare.
_BUILTIN_TRAITS: dict[str, TraitDecl] = {
    "Copy": TraitDecl("Copy", ("a",), (), False),
    "Show": TraitDecl("Show", ("a",), (
        TraitMethod("show", STFn(TName("a"), TName("String"))),), False),
}


def _promised_types(
    decl: ImplDecl, traits: dict[str, TraitDecl], takes: dict[str, int], fresh: Fresh
) -> dict[str, Mono]:
    """What the trait says of each method, at the type this impl is run for.

    That is every type with the name: a value carries its constructor and not its type
    arguments, so the machine gives a Box(Float) to an impl for Box(Int) as well.  The
    impl may leave them out, and be for Box.
    takes: how many arguments each type has."""
    trait = traits.get(decl.trait_name)
    where = f"impl {decl.trait_name} for {_for_type_name(decl)}"
    if trait is None:
        raise TypeError(f"{where}: unknown trait {decl.trait_name}")
    if not decl.methods:
        return {}
    own: dict[str, TVar] = {}
    args = [syntype_to_mono(t, own, fresh) for t in (*decl.trait_args, decl.for_type)]
    if len(args) != len(trait.params):
        raise TypeError(f"{where}: the trait takes {len(trait.params)} type(s), "
                        f"not {len(args)}")
    match args[-1]:
        case TApp(head=n, args=given):
            args[-1] = TApp(n, tuple(fresh.var() for _ in given))
        case TCon(name=n) if takes.get(n):
            args[-1] = TApp(n, tuple(fresh.var() for _ in range(takes[n])))
    # A name the trait's parameters do not bind is the method's own.
    out = {m.name: syntype_to_mono(m.typ, dict(zip(trait.params, args)), fresh)
           for m in trait.methods}
    for m in decl.methods:
        if m.name not in out:
            raise TypeError(f"{where}: the trait has no method {m.name}")
    return out


def _for_type_name(decl: ImplDecl) -> str:
    """Extract the concrete type name from an impl's for_type."""
    match decl.for_type:
        case TName(name=n):
            return n
        case STApply(name=n):
            return n
        case STUnit():
            return "()"
        case _:
            return "?"


def _fn_type_from_annotations(decl: "FnDecl", fresh: Fresh) -> "Mono | None":
    """Extract the full function type from a FnDecl's annotations.
    Returns None if any param or the return type is unannotated.
    Used by the mutual-recursion pre-pass.
    """
    if decl.return_type is None:
        return None
    tvar_env: dict[str, TVar] = {}
    param_monos: list[Mono] = []
    for p in decl.params:
        if p.ann is None:
            return None
        param_monos.append(syntype_to_mono(p.ann, tvar_env, fresh))
    ret_t = syntype_to_mono(decl.return_type, tvar_env, fresh)
    fn_t: Mono = ret_t
    for pt in reversed(param_monos):
        fn_t = TFn(pt, fn_t)
    return fn_t


@dataclass
class Module:
    """What a module that has been checked holds for the ones that import it."""
    program: Program
    env: Env                      # its own top-level names
    copy_types: frozenset[str]    # these two for the whole program so far
    show_types: frozenset[str]
    traits: dict[str, TraitDecl]  # its own
    needs: Needs
    visible: dict[str, str]       # the names it can use, and the path of whose they are
    run_names: dict[str, str] = field(default_factory=dict)   # see _separate_modules


def typecheck(
    program: Program,
    source_file: str | None = None,
    _loaded: dict[str, Module | None] | None = None,
    _owners: Owners | None = None,
) -> TProgram:
    """Type-check a parsed Program and return a TProgram.

    source_file: path of the file being checked (for resolving imports).
    _loaded: the modules by path, None for one still being checked, and "" for the path
    of the program itself.  When all is done they are in the order that their
    declarations have in the TProgram.
    _owners: what each global name stands for, across every module of the program.
    """
    path = "" if _owners is None else str(pathlib.Path(source_file or "").resolve())
    env, copy_types = _initial_env()
    fresh = Fresh()
    typed_decls: list[TDecl] = []
    # Primitives always implement Show; user types are added in Pass 1.
    show_types: frozenset[str] = frozenset({"Int", "Float", "Bool", "String"})
    traits: dict[str, TraitDecl] = dict(_BUILTIN_TRAITS)
    needs: Needs = {}
    visible: dict[str, str] = {}
    if _loaded is None:
        _loaded = {}
    if _owners is None:
        _owners = dict.fromkeys(env)
        _owners.update(
            (m.name, t) for t in _BUILTIN_TRAITS.values() for m in t.methods
        )

    # Pass 0: resolve imports — load and type-check each imported module,
    # then merge exported names into the current env and prepend their typed
    # declarations so the lowerer/backends can see the function bodies.
    if source_file:
        src_dir = os.path.dirname(os.path.abspath(source_file))
        for imp in program.imports:
            copy_types, show_types, imp_decls = _load_import(
                imp, src_dir, env, copy_types, show_types, _loaded, traits, _owners,
                needs, visible
            )
            typed_decls.extend(imp_decls)
    imported = len(typed_decls)
    impls: set[str | tuple[str, str]] = set()
    for d in typed_decls:
        if isinstance(d, TImplDecl):
            _claim_impl(d.trait_name, d.for_type, d.methods, impls)
    # A module that is imported twice has its impls in typed_decls only once, and that
    # may be in another module's.
    impls.update(key for key in needs if isinstance(key, tuple))

    # A name that is declared here is this module's in all of it, also above the
    # declaration, and never the builtin or the imported one it is spelled like.
    for decl in program.decls:
        if isinstance(decl, (FnDecl, LetDecl)):
            env.pop(decl.name, None)
            needs.pop(decl.name, None)
            visible[decl.name] = path
    ready = impls | set(env)
    _refuse_shared_types(program, source_file, _loaded)

    # Pass 1: register type declarations, trait methods, Copy impls, and Show impls.
    # Copy and Show impls must be processed here so pass 2 sees them.
    for decl in program.decls:
        if isinstance(decl, ImplDecl):
            _claim_impl(decl.trait_name, _for_type_name(decl), decl.methods, impls)
        if isinstance(decl, TypeDecl):
            # Every literal, operator and builtin function would go on meaning the
            # builtin type, which has no constructors.
            if decl.name in ("Int", "Float", "String", "IO"):
                raise TypeError(f"type {decl.name} has the name of a builtin one")
            copy_types = _register_type_decl(decl, env, fresh, copy_types)
        elif isinstance(decl, TraitDecl):
            _claim_methods(decl, _owners)
            _register_trait_decl(decl, env, fresh)
            traits[decl.name] = decl
        elif isinstance(decl, (FnDecl, LetDecl)):
            _claim_function(decl, _owners)
        elif isinstance(decl, ImplDecl) and decl.trait_name == "Copy":
            copy_types = copy_types | frozenset({_for_type_name(decl)})
        elif isinstance(decl, ImplDecl) and decl.trait_name == "Show":
            show_types = show_types | frozenset({_for_type_name(decl)})

    # Pass 1.5: pre-register fully-annotated function types so that mutually
    # recursive functions can find each other during body type-checking.
    # Functions without complete annotations are skipped; they fall back to
    # the sequential (self-recursion-only) path.
    for decl in program.decls:
        if isinstance(decl, FnDecl) and decl.name not in env:
            ann_t = _fn_type_from_annotations(decl, fresh)
            if ann_t is not None:
                env[decl.name] = Scheme((), ann_t)

    takes = {"List": 1, "Result": 2}
    for p in (*(m.program for m in _loaded.values() if m is not None), program):
        takes.update((d.name, len(d.params)) for d in p.decls if isinstance(d, TypeDecl))

    # Pass 2: check value declarations and impl blocks.
    for decl in program.decls:
        match decl:
            case FnDecl():
                tdecl, sc = check_fn_decl(decl, env, fresh, copy_types, show_types)
                env[decl.name] = sc
                typed_decls.append(tdecl)

            case LetDecl():
                tdecl, sc = check_let_decl(decl, env, fresh, copy_types, show_types)
                env[decl.name] = sc
                typed_decls.append(tdecl)

            case TypeDecl():
                if isinstance(decl.body, tuple):
                    tve: dict[str, TVar] = {}
                    variants = tuple(
                        TVariant(v.name, tuple(
                            syntype_to_mono(f, tve, fresh) for f in v.payload
                        ))
                        for v in decl.body
                    )
                    typed_decls.append(
                        TTypeDecl(decl.name, decl.params, variants, decl.exported,
                                  tuple(tve.get(p) for p in decl.params))
                    )
                else:
                    typed_decls.append(
                        TTypeDecl(decl.name, decl.params, None, decl.exported)
                    )

            case ImplDecl():
                type_name = _for_type_name(decl)
                promised = _promised_types(decl, traits, takes, fresh)
                method_decls: list[TFnDecl] = []
                for m in decl.methods:
                    fn = FnDecl(
                        name=m.name, bounds=(), params=m.params,
                        return_type=None, body=m.body, exported=False,
                    )
                    tdecl, _ = check_fn_decl(fn, env, fresh, copy_types, show_types,
                                             promised[m.name])
                    method_decls.append(tdecl)
                typed_decls.append(
                    TImplDecl(decl.trait_name, type_name, tuple(method_decls))
                )

            case TraitDecl():
                pass   # already handled in pass 1

    types = {d.name: d
             for p in (*(m.program for m in _loaded.values() if m is not None), program)
             for d in p.decls if isinstance(d, TypeDecl)}
    _refuse_copies(
        [d for d in program.decls if isinstance(d, ImplDecl)], types, copy_types)
    _check_impls(typed_decls[imported:], needs, _owners, copy_types)
    _check_order(typed_decls[imported:], ready, _owners)
    _refuse_builtin_types(program, env)

    own: list[str] = []
    for decl in program.decls:
        if isinstance(decl, TypeDecl) and isinstance(decl.body, tuple):
            own += [v.name for v in decl.body]
        elif isinstance(decl, TraitDecl):
            own += [m.name for m in decl.methods]
        elif isinstance(decl, (FnDecl, LetDecl)):
            own.append(decl.name)
    _loaded.pop(path, None)     # a dict keeps its order, and this one is done last
    _loaded[path] = Module(
        program, {n: env[n] for n in own}, copy_types, show_types,
        {d.name: d for d in program.decls if isinstance(d, TraitDecl)}, needs, visible)
    if path == "":
        typed_decls = _separate_modules(typed_decls, _loaded)
    return TProgram(program.module, tuple(typed_decls), _bare_methods(typed_decls, _loaded))


def _bare_methods(decls: list[TDecl], loaded: dict[str, Module | None]) -> frozenset[str]:
    """The trait methods that have no impl, by the names they have in decls."""
    declared = {
        module.run_names.get(m.name, m.name)
        for module in loaded.values() if module is not None
        for trait in module.traits.values() for m in trait.methods
    }
    return frozenset(declared - {
        m.name for d in decls if isinstance(d, TImplDecl) for m in d.methods})


def _separate_modules(decls: list[TDecl], loaded: dict[str, Module]) -> list[TDecl]:
    """Give the functions and lets of different modules different names.

    The machine has one environment for the whole program, where a name means the last
    thing declared with it.  So a name that two modules declare gets the module's name
    added, `help$P`, in all of them but the last, and one that is a builtin's gets it
    everywhere: another module may use the builtin.  No name in the source has a `$`.

    Leaves in run_names of each module those of its visible names that were changed."""
    if len(loaded) < 2:
        return decls
    builtin = _initial_env()[0]
    last: dict[str, str] = {}
    for path, module in loaded.items():
        last.update((n, path) for n, whose in module.visible.items() if whose == path)
    new: dict[tuple[str, str], str] = {}
    for path, module in loaded.items():
        for n, whose in module.visible.items():
            if whose == path and (n in builtin or last[n] != path):
                name = base = f"{n}${module.program.module}"
                i = 1
                while name in new.values():     # two files may call themselves the same
                    i += 1
                    name = f"{base}${i}"
                new[path, n] = name
    if not new:
        return decls

    todo = iter(decls)
    out: list[TDecl] = []
    for module in loaded.values():
        names = module.run_names = {
            n: new[whose, n] for n, whose in module.visible.items() if (whose, n) in new
        }
        for d in module.program.decls:
            if not isinstance(d, TraitDecl):    # which leaves nothing in decls
                out.append(_rename_decl(next(todo), names))
    return out


def _rename_decl(d: TDecl, names: dict[str, str]) -> TDecl:
    match d:
        case TFnDecl(name=n, params=params, body=b):
            inner = _without(names, {p for p, _ in params})
            return replace(d, name=names.get(n, n), body=_rename(b, inner))
        case TLetDecl(name=n, value=v):
            return replace(d, name=names.get(n, n), value=_rename(v, names))
        case TImplDecl(methods=methods):
            return replace(d, methods=tuple(_rename_decl(m, names) for m in methods))
    return d


def _without(names: dict[str, str], local: set[str]) -> dict[str, str]:
    return {n: new for n, new in names.items() if n not in local}


def _rename(e: TExpr, names: dict[str, str]) -> TExpr:
    """e with the names from outside it changed as names says."""
    match e:
        case XVar(name=n):
            return replace(e, name=names[n]) if n in names else e
        case TTupleExpr(elems=es):
            return replace(e, elems=tuple(_rename(x, names) for x in es))
        case XApply(fn=f, args=args):
            return replace(e, fn=_rename(f, names),
                           args=tuple(_rename(a, names) for a in args))
        case TBinOp(left=l, right=r):
            return replace(e, left=_rename(l, names), right=_rename(r, names))
        case TUnaryOp(operand=o):
            return replace(e, operand=_rename(o, names))
        case TLetExpr(name=n, value=v, body=b):
            return replace(e, value=_rename(v, names),
                           body=_rename(b, _without(names, {n})))
        case TIfExpr(cond=c, then_=t, else_=f):
            return replace(e, cond=_rename(c, names), then_=_rename(t, names),
                           else_=_rename(f, names))
        case TMatchExpr(scrutinee=s, arms=arms):
            return replace(e, scrutinee=_rename(s, names), arms=tuple(
                (p, _rename(b, _without(names, _pattern_names(p)))) for p, b in arms))
        case TLambda(params=params, body=b):
            return replace(e, body=_rename(b, _without(names, {n for n, _ in params})))
    return e


def _load_import(
    imp: object,       # ImportDecl
    src_dir: str,
    env: Env,
    copy_types: frozenset[str],
    show_types: frozenset[str],
    loaded: dict[str, Module | None],
    traits: dict[str, TraitDecl],
    owners: Owners,
    needs: Needs,
    visible: dict[str, str],
) -> tuple[frozenset[str], frozenset[str], list[TDecl]]:
    """Find, parse, type-check, and merge one import into env, traits, needs and visible.

    Returns the updated copy_types and show_types, and the typed declarations for the
    backends to lower: the module's and those of its own imports, except what an earlier
    import has already brought in.
    """
    module_name = imp.module   # type: ignore
    candidates = [
        pathlib.Path(src_dir) / f"{module_name.lower()}.lark",
        pathlib.Path(src_dir) / f"{module_name}.lark",
    ]
    path = next((p for p in candidates if p.exists()), None)
    if path is None:
        return copy_types, show_types, []   # module not found

    abs_path = str(path.resolve())
    decls: list[TDecl] = []
    if abs_path not in loaded:
        loaded[abs_path] = None
        decls = list(typecheck(
            _parser.parse_file(abs_path), abs_path, loaded, owners).decls)
    module = loaded[abs_path]
    if module is None:
        return copy_types, show_types, []   # it imports itself, by way of this one

    # An impl is there for the whole program, exposed or not.
    copy_types = copy_types | module.copy_types
    show_types = show_types | module.show_types
    traits.update(module.traits)

    # Determine which names to expose.
    exposing = imp.exposing if imp.exposing else None  # type: ignore

    def _should_expose(name: str) -> bool:
        if exposing is None:
            return True
        if name in exposing:
            return True
        # Importing a type also exposes its constructors.
        if name[0].isupper():
            sc = module.env.get(name)
            if sc:
                t = sc.body
                while isinstance(t, TFn):
                    t = t.result
                con_type = t.name if isinstance(t, TCon) else (t.head if isinstance(t, TApp) else None)
                if con_type and con_type in exposing:
                    return True
        return False

    for name, sc in module.env.items():
        if name not in _initial_env()[0] and _should_expose(name):
            env[name] = sc
            needs.pop(name, None)
            if module.visible.get(name) == abs_path:
                visible[name] = abs_path

    for key, need in module.needs.items():
        if isinstance(key, tuple) or (key in module.env and _should_expose(key)):
            needs[key] = need

    return copy_types, show_types, decls


# -- CLI --

if __name__ == "__main__":
    import pprint

    if len(sys.argv) < 2:
        print("usage: infer.py <file.lark>", file=sys.stderr)
        sys.exit(1)

    path = sys.argv[1]
    prog = _parser.parse_file(path)

    try:
        tprog = typecheck(prog, source_file=path)
        pprint.pprint(tprog)
    except (TypeError, AffineError) as e:
        print(f"type error: {e}", file=sys.stderr)
        sys.exit(1)
