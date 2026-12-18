#pragma once
#include "term.h"
#include "eval.h"

/*
 * Bidirectional type checker for dependent type theory.
 *
 * TCtx is a parallel to Env: TCtx[i] holds the *type* (as a Val) of the
 * variable at de Bruijn index i.  Env[i] holds its *value*.
 *
 * Both lists are extended simultaneously when entering a binder:
 *   - TCtx gets the evaluated domain type
 *   - Env  gets a fresh neutral (vl_neutral at the current depth)
 */

typedef struct TCtx TCtx;
struct TCtx {
    char *name;   /* hint for error messages */
    Val  *type;
    TCtx *next;
};

/*
 * infer(a, depth, tctx, env, t)
 *   Returns the type of t as a semantic value, or NULL on error.
 *   Works for: Var, App, Pi, Type, annotated terms (t : T).
 *   Fails for bare Lam (no type annotation available).
 *
 * check(a, depth, tctx, env, t, ty)
 *   Verifies t has type ty.  Returns 1 on success, 0 on error.
 *   Works for Lam against a Pi type; falls back to infer + conv otherwise.
 *
 * conv(a, depth, u, v)
 *   Definitional equality.  Both u and v must be semantic values (output
 *   of nbe_eval).  Includes eta-expansion for functions.
 */

Val *infer(Arena *a, int depth, TCtx *tctx, Env *env, Term *t);
int  check(Arena *a, int depth, TCtx *tctx, Env *env, Term *t, Val *ty);
int  conv (Arena *a, int depth, Val  *u,    Val  *v);

/*
 * Validate the pieces of a data declaration (called by parse_data before the
 * names are registered).  Families live in Type_0.
 *
 * check_family_kind: kind = Π params. Π indices. Type must be well-formed.
 * check_ctor_type:   full = Π params. Π args. F …   must be well-formed, and
 *   every argument type (parameters excepted) must itself live in Type_0.
 *   Without the size condition  data V where mk : Π(A : Type). (A → V) → V
 *   puts Type inside Type_0, and Russell's paradox follows.
 *
 * Both are closed terms.  Return 1 if accepted, 0 on error (already printed).
 */
int check_family_kind(Arena *a, const char *fam, Term *kind);
int check_ctor_type  (Arena *a, const char *fam, const char *ctor,
                      Term *full, int n_params);

/* Quote v to a term and print it (requires arena for scratch allocation). */
void val_print_tctx(Arena *a, Val *v, int depth, TCtx *tctx);
