import Proof.Kernel
import Proof.Identity
import Proof.Descend
import Proof.CEK
import Proof.Lists
import Proof.Quicksort
import Proof.Theorems
import Proof.CheckerTests
import Proof.Consistency
import Cubical.Interval

/-!
# Axiom audit

The build fails if any of the theorems starts to depend on `sorry`, or on axioms other than
those stated here. The three that occur are Lean's usual ones.
-/

/-- info: 'Proof.Kernel.fix_inconsistent' does not depend on any axioms -/
#guard_msgs in #print axioms Proof.Kernel.fix_inconsistent

/-- info: 'Proof.Kernel.trunc_inconsistent' does not depend on any axioms -/
#guard_msgs in #print axioms Proof.Kernel.trunc_inconsistent

/-- info: 'Proof.Kernel.smallV_inconsistent' does not depend on any axioms -/
#guard_msgs in #print axioms Proof.Kernel.smallV_inconsistent

/-- info: 'Proof.Identity.no_univalence' does not depend on any axioms -/
#guard_msgs in #print axioms Proof.Identity.no_univalence

/-- info: 'Proof.Lark.Step.det' depends on axioms: [propext, Classical.choice] -/
#guard_msgs in #print axioms Proof.Lark.Step.det

/-- info: 'Proof.Lark.exists_form_fails' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.exists_form_fails

/-- info: 'Proof.Lark.progress' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.progress

/-- info: 'Proof.Lark.fund' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.fund

/-- info: 'Proof.Lark.safety' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.safety

/-- info: 'Proof.Lark.int_sound' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.int_sound

/-- info: 'Proof.Lark.State.stuck_iff_done' depends on axioms: [propext, Classical.choice] -/
#guard_msgs in #print axioms Proof.Lark.State.stuck_iff_done

/-- info: 'Proof.Lark.simulation' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.simulation

/-- info: 'Proof.Lark.cek_iff_step' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.cek_iff_step

/-- info: 'Proof.Lark.cek_int_sound' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.cek_int_sound

/-- info: 'Proof.Lark.loop_never_halts' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.loop_never_halts

/-- info: 'Proof.Lark.Lists.sort_sound' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.sort_sound

/-- info: 'Proof.Lark.Lists.sum_sound' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.sum_sound

/-- info: 'Proof.Lark.Lists.badInsert_refused' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.badInsert_refused

/-- info: 'Proof.Lark.Lists.total_ok' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.total_ok

/-- info: 'Proof.Lark.Lists.strengthen_refused' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.strengthen_refused

/-- info: 'Proof.Lark.Lists.unsorted_refused' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.unsorted_refused

/-- info: 'Proof.Lark.Lists.join_sound' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.join_sound

/-- info: 'Proof.Lark.Lists.forall_empty' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.forall_empty

/-- info: 'Proof.Lark.Lists.join_needs_upper' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.join_needs_upper

/-- info: 'Proof.Lark.Lists.sort_perm' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.sort_perm

/-- info: 'Proof.Lark.Lists.sort_halts' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.sort_halts

/-- info: 'Proof.Lark.Lists.sort_correct' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.sort_correct

/-- info: 'Proof.Lark.Lists.type_not_enough' depends on axioms: [propext, Classical.choice] -/
#guard_msgs in #print axioms Proof.Lark.Lists.type_not_enough

/-- info: 'Proof.Lark.Lists.sum_correct' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.sum_correct

/-- info: 'Proof.Lark.Lists.join_run' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Lists.join_run

/-- info: 'Proof.Lark.Quicksort.quick_ok' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Quicksort.quick_ok

/-- info: 'Proof.Lark.Quicksort.quick_correct' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Quicksort.quick_correct

/-- info: 'Proof.Lark.Quicksort.quick_eq_sort' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Quicksort.quick_eq_sort

/-- info: 'Proof.Lark.Checker.check_sound' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Checker.check_sound

/-- info: 'Proof.Lark.Checker.check_int' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Checker.check_int

/-- info: 'Proof.Lark.CheckerTests.sort_ok'' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.CheckerTests.sort_ok'

/-- info: 'Proof.Lark.CheckerTests.quick_ok'' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.CheckerTests.quick_ok'

/-- info: 'Proof.Lcore.sound' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lcore.sound

/-- info: 'Proof.Lcore.consistent' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lcore.consistent

/-- info: 'Proof.Lcore.nat_canonical' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lcore.nat_canonical

/-- info: 'Proof.Lcore.sum_canonical' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lcore.sum_canonical

/-- info: 'Proof.Lcore.tt_ne_ff' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lcore.tt_ne_ff

/-- info: 'Proof.Lcore.no_type_in_type' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lcore.no_type_in_type

/-- info: 'Proof.Lcore.no_univalence' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lcore.no_univalence

/-- info: 'Cubical.IExp.val_nf' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Cubical.IExp.val_nf

/-- info: 'Cubical.IExp.eq_iff' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Cubical.IExp.eq_iff

/-- info: 'Cubical.Side.le_iff' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Cubical.Side.le_iff

/-- info: 'Proof.Lark.Checker.checkThms_ok' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms Proof.Lark.Checker.checkThms_ok
