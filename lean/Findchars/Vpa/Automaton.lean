import Findchars.Spec

/-!
# The quote filter as an automaton

A visibly pushdown automaton with one kind of bracket that does not nest: the
stack stays empty and two states remain, inside and outside. The state after
`n` lanes is therefore a prefix XOR, and it carries over from chunk to chunk.
Rust and Java both compute it that way.
-/

namespace Findchars

/-- `t 0 ^ … ^ t i`. -/
def parity (t : Nat → Bool) : Nat → Bool
  | 0 => t 0
  | i + 1 => parity t i ^^ t (i + 1)

/-- The quote filter as a sequential scan: `inside` flips at each quote; quotes
stay, other matches inside a region are dropped. -/
def quoteScan (quote : Option Byte) (inside : Bool) : List Byte → List Byte × Bool
  | [] => ([], inside)
  | b :: l =>
    match quote with
    | none => (b :: l, inside)
    | some q =>
      let inside' := inside ^^ (b == q)
      let r := quoteScan quote inside' l
      ((if b == q || !inside' then b else 0) :: r.1, r.2)

theorem parity_succ (t : Nat → Bool) (i : Nat) :
    parity t (i + 1) = (t 0 ^^ parity (fun j => t (j + 1)) i) := by
  induction i with
  | zero => rfl
  | succ i ih => rw [parity, ih, parity, Bool.xor_assoc]

theorem quoteScan_length (quote : Option Byte) (inside : Bool) (l : List Byte) :
    (quoteScan quote inside l).1.length = l.length := by
  induction l generalizing inside with
  | nil => rfl
  | cons b l ih => cases quote <;> simp [quoteScan, ih]

theorem quoteScan_none (inside : Bool) (l : List Byte) :
    quoteScan none inside l = (l, inside) := by cases l <;> rfl

theorem quoteScan_getElem (q : Byte) (inside : Bool) (l : List Byte) (i : Nat)
    (h : i < l.length) :
    (quoteScan (some q) inside l).1[i]'(by rw [quoteScan_length]; exact h) =
      if l[i] == q || !(inside ^^ parity (fun j => l.getD j 0 == q) i) then l[i] else 0 := by
  induction l generalizing inside i with
  | nil => cases h
  | cons b l ih =>
    cases i with
    | zero => simp [quoteScan, parity]
    | succ i =>
      have := ih (inside ^^ (b == q)) i (by simpa using h)
      simp only [quoteScan, List.getElem_cons_succ, this, parity_succ]
      simp

theorem quoteScan_state (q : Byte) (inside : Bool) (l : List Byte) (h : 0 < l.length) :
    (quoteScan (some q) inside l).2 =
      (inside ^^ parity (fun j => l.getD j 0 == q) (l.length - 1)) := by
  induction l generalizing inside with
  | nil => cases h
  | cons b l ih =>
    cases l with
    | nil => simp [quoteScan, parity]
    | cons c l =>
      have := ih (inside ^^ (b == q)) (by simp)
      rw [quoteScan]
      simp only [this, List.length_cons, Nat.add_sub_cancel, parity_succ]
      simp

theorem quoteScan_no_quote (q : Byte) (l : List Byte) (h : ∀ b ∈ l, b ≠ q) :
    quoteScan (some q) false l = (l, false) := by
  induction l with
  | nil => rfl
  | cons b l ih =>
    have hb : (b == q) = false := by simpa using h b List.mem_cons_self
    simp [quoteScan, hb, ih fun b hb => h b (List.mem_cons_of_mem _ hb)]

theorem quoteScan_append (quote : Option Byte) (inside : Bool) (a b : List Byte) :
    quoteScan quote inside (a ++ b) =
      ((quoteScan quote inside a).1 ++ (quoteScan quote (quoteScan quote inside a).2 b).1,
        (quoteScan quote (quoteScan quote inside a).2 b).2) := by
  cases quote with
  | none => simp [quoteScan_none]
  | some q =>
    induction a generalizing inside with
    | nil => rfl
    | cons x a ih => simp [quoteScan, ih]

theorem quoteScan_zeroes (quote : Option Byte) (hq : quote ≠ some 0) (inside : Bool) (n : Nat) :
    quoteScan quote inside (List.replicate n 0) = (List.replicate n 0, inside) := by
  cases quote with
  | none => exact quoteScan_none _ _
  | some q =>
    have h : ((0 : Byte) == q) = false := by
      rw [beq_eq_false_iff_ne]; intro e; exact hq (by rw [e])
    induction n with
    | zero => rfl
    | succ n ih =>
      rw [List.replicate_succ]
      simp only [quoteScan, h, Bool.xor_false, ih, ite_self]

theorem parity_congr {t u : Nat → Bool} (i : Nat) (h : ∀ j ≤ i, t j = u j) :
    parity t i = parity u i := by
  induction i with
  | zero => exact h 0 (Nat.le_refl _)
  | succ i ih => rw [parity, parity, ih fun j hj => h j (by omega), h (i + 1) (Nat.le_refl _)]

end Findchars
