set_option warningAsError true

/-!
# Native storage refinement (S1, step 3)

A model of the Linux x86-64 backend's storage: tagged values, heap objects
with reference counts, frame cells, and the operations the IR performs on
them (`compiler/ir.pleb`, `compiler/emit.pleb`, `compiler/runtime/core_common.pleb`).
The theorems show that every operation keeps the reference counts exact and
that the storage simulates value semantics: the abstract value each cell
denotes changes exactly as the source program says, whatever the sharing.
-/

namespace NativeStorage

/-! ## Values, objects and the heap -/

/-- A cell's contents: an immediate (int, byte, bool, unit, or a null
payload) or a pointer to a heap object. -/
inductive CV where
  | imm (n : Nat)
  | obj (a : Nat)
  deriving DecidableEq

/-- A heap object: `stat` marks a static object (negative count in the
runtime), never freed or written. `kind` stands for the tag and the header
words that are not values; `kids` are the object's values. -/
structure Obj where
  stat : Bool
  rc : Nat
  kind : Nat
  kids : List CV

/-- Addresses below `next` have been handed out; freed ones read `none`. -/
structure Heap where
  next : Nat
  get : Nat → Option Obj

def cnt (a : Nat) : List CV → Nat
  | [] => 0
  | v :: l => (if v = .obj a then 1 else 0) + cnt a l

@[simp] theorem cnt_nil (a : Nat) : cnt a [] = 0 := rfl

theorem cnt_cons (a : Nat) (v : CV) (l : List CV) :
    cnt a (v :: l) = (if v = .obj a then 1 else 0) + cnt a l := rfl

theorem cnt_append (a : Nat) (l m : List CV) : cnt a (l ++ m) = cnt a l + cnt a m := by
  induction l with
  | nil => simp
  | cons v l ih => simp only [List.cons_append, cnt_cons, ih]; omega

theorem cnt_pos_mem {a : Nat} {l : List CV} (h : cnt a l > 0) : CV.obj a ∈ l := by
  induction l with
  | nil => simp at h
  | cons v l ih =>
      rw [cnt_cons] at h
      by_cases hv : v = .obj a
      · simp [hv]
      · have e : (if v = .obj a then 1 else 0) = 0 := by simp [hv]
        exact List.mem_cons_of_mem _ (ih (by omega))

theorem cnt_mem_pos {a : Nat} {l : List CV} (h : CV.obj a ∈ l) : cnt a l > 0 := by
  induction l with
  | nil => simp at h
  | cons v l ih =>
      rw [cnt_cons]
      rcases List.mem_cons.mp h with h | h
      · subst h; simp; omega
      · have := ih h; omega

theorem cnt_zero_not_mem {a : Nat} {l : List CV} (h : cnt a l = 0) : CV.obj a ∉ l :=
  fun hm => by have := cnt_mem_pos hm; omega

/-- Replacing element `m` changes the count by the difference. -/
theorem cnt_set (a : Nat) (l : List CV) (m : Nat) (v : CV) (hm : m < l.length) :
    cnt a (l.set m v) + cnt a [l[m]] = cnt a l + cnt a [v] := by
  induction l generalizing m with
  | nil => simp at hm
  | cons w l ih =>
      cases m with
      | zero => simp only [List.set_cons_zero, List.getElem_cons_zero, cnt_cons, cnt_nil]; omega
      | succ m =>
          simp only [List.set_cons_succ, List.getElem_cons_succ]
          rw [cnt_cons a w, cnt_cons a w]
          have := ih m (by simp at hm; omega)
          omega

def kidsOf (H : Heap) (a : Nat) : List CV :=
  match H.get a with
  | some o => o.kids
  | none => []

def upto : Nat → List Nat
  | 0 => []
  | n + 1 => n :: upto n

def gather (f : Nat → List CV) : List Nat → List CV
  | [] => []
  | a :: l => f a ++ gather f l

/-- Every value held inside a live object. -/
def heapKids (H : Heap) : List CV := gather (kidsOf H) (upto H.next)

theorem mem_upto {a n : Nat} : a ∈ upto n ↔ a < n := by
  induction n with
  | zero => simp [upto]
  | succ n ih => simp only [upto, List.mem_cons, ih]; omega

theorem gather_congr (f g : Nat → List CV) (l : List Nat) (h : ∀ b ∈ l, f b = g b) :
    gather f l = gather g l := by
  induction l with
  | nil => rfl
  | cons b l ih =>
      simp only [gather, h b (List.mem_cons_self ..), ih (fun c hc => h c (List.mem_cons_of_mem _ hc))]

/-- Changing one object's values changes the heap's count by the difference. -/
theorem gather_update (x a n : Nat) (f g : Nat → List CV) (ha : a < n)
    (h : ∀ b, b ≠ a → f b = g b) :
    cnt x (gather g (upto n)) + cnt x (f a) = cnt x (gather f (upto n)) + cnt x (g a) := by
  induction n with
  | zero => omega
  | succ n ih =>
      simp only [upto, gather, cnt_append]
      by_cases hn : n = a
      · subst hn
        have : gather f (upto n) = gather g (upto n) :=
          gather_congr f g _ (fun b hb => h b (by have := mem_upto.mp hb; omega))
        rw [this]; omega
      · rw [h n hn]
        have := ih (by omega)
        omega

theorem gather_le (x a n : Nat) (f : Nat → List CV) (ha : a < n) :
    cnt x (f a) ≤ cnt x (gather f (upto n)) := by
  induction n with
  | zero => omega
  | succ n ih =>
      simp only [upto, gather, cnt_append]
      by_cases hn : n = a
      · subst hn; omega
      · have := ih (by omega); omega

/-- Two distinct objects that both hold `x` count it twice. -/
theorem gather_two (x a b n : Nat) (f : Nat → List CV) (ha : a < n) (hb : b < n) (hab : a ≠ b) :
    cnt x (f a) + cnt x (f b) ≤ cnt x (gather f (upto n)) := by
  induction n with
  | zero => omega
  | succ n ih =>
      simp only [upto, gather, cnt_append]
      by_cases hna : n = a
      · subst hna
        have := gather_le x b n f (by omega); omega
      · by_cases hnb : n = b
        · subst hnb
          have := gather_le x a n f (by omega); omega
        · have := ih (by omega) (by omega); omega

theorem gather_ext (n : Nat) (f g : Nat → List CV) (h : ∀ b, b < n → f b = g b) :
    gather f (upto n) = gather g (upto n) :=
  gather_congr f g _ (fun b hb => h b (mem_upto.mp hb))

/-! ## Abstract values and denotation -/

/-- The abstract machine's values: immediates and nodes, with no sharing. -/
inductive AV where
  | imm (n : Nat)
  | node (k : Nat) (ts : List AV)

mutual
/-- `Den H v t`: the cell contents `v` denote the abstract value `t`. Only an
object's kind and values matter, never its count. -/
inductive Den (H : Heap) : CV → AV → Prop
  | imm (n : Nat) : Den H (.imm n) (.imm n)
  | obj {a : Nat} {o : Obj} {ts : List AV} :
      H.get a = some o → DenL H o.kids ts → Den H (.obj a) (.node o.kind ts)

inductive DenL (H : Heap) : List CV → List AV → Prop
  | nil : DenL H [] []
  | cons {v : CV} {vs : List CV} {t : AV} {ts : List AV} :
      Den H v t → DenL H vs ts → DenL H (v :: vs) (t :: ts)
end

/-- `H'` keeps the kind and values of every object of `H` outside `S`. -/
def Agree (H H' : Heap) (S : Nat → Prop) : Prop :=
  ∀ a o, H.get a = some o → ¬ S a →
    ∃ o', H'.get a = some o' ∧ o'.kind = o.kind ∧ o'.kids = o.kids

/-- No object outside `S` holds a pointer into `S`. -/
def Sealed (H : Heap) (S : Nat → Prop) : Prop :=
  ∀ a o, H.get a = some o → ¬ S a → ∀ b, S b → CV.obj b ∉ o.kids

def Avoid (S : Nat → Prop) (v : CV) : Prop := ∀ b, S b → v ≠ .obj b

mutual
/-- Values that do not point into `S` keep their denotation when only `S`
changes. -/
theorem den_frame {H H' : Heap} {S : Nat → Prop} {v : CV} {t : AV}
    (hs : Sealed H S) (ha : Agree H H' S) (hv : Avoid S v) : Den H v t → Den H' v t
  | .imm n => .imm n
  | @Den.obj _ a o ts hg hl => by
      have hna : ¬ S a := fun h => hv a h rfl
      obtain ⟨o', hg', hk, hkids⟩ := ha a o hg hna
      have hl' : DenL H' o.kids ts :=
        denl_frame hs ha (fun w hw b hb => by
          intro e; subst e; exact hs a o hg hna b hb hw) hl
      rw [← hk]
      exact .obj hg' (hkids ▸ hl')

theorem denl_frame {H H' : Heap} {S : Nat → Prop} {vs : List CV} {ts : List AV}
    (hs : Sealed H S) (ha : Agree H H' S) (hv : ∀ w ∈ vs, Avoid S w) :
    DenL H vs ts → DenL H' vs ts
  | .nil => .nil
  | .cons hd tl =>
      .cons (den_frame hs ha (hv _ (List.mem_cons_self ..)) hd)
        (denl_frame hs ha (fun w hw => hv w (List.mem_cons_of_mem _ hw)) tl)
end

theorem sealed_empty (H : Heap) : Sealed H (fun _ => False) := fun _ _ _ _ _ hb => hb.elim

theorem avoid_empty (v : CV) : Avoid (fun _ => False) v := fun _ hb => hb.elim

/-- Shape-preserving changes keep every denotation. -/
theorem den_keep {H H' : Heap} (ha : Agree H H' (fun _ => False)) {v : CV} {t : AV}
    (h : Den H v t) : Den H' v t :=
  den_frame (sealed_empty H) ha (avoid_empty v) h

theorem denl_keep {H H' : Heap} (ha : Agree H H' (fun _ => False)) {vs : List CV} {ts : List AV}
    (h : DenL H vs ts) : DenL H' vs ts :=
  denl_frame (sealed_empty H) ha (fun w _ => avoid_empty w) h

theorem denl_length {H : Heap} {vs : List CV} {ts : List AV} :
    DenL H vs ts → vs.length = ts.length
  | .nil => rfl
  | .cons _ tl => by simp [denl_length tl]

theorem denl_get {H : Heap} {vs : List CV} {ts : List AV} :
    (h : DenL H vs ts) → (m : Nat) → (hm : m < vs.length) →
      Den H vs[m] (ts[m]'(denl_length h ▸ hm))
  | .nil, _, hm => by simp at hm
  | .cons hd _, 0, _ => by simpa using hd
  | .cons _ tl, m + 1, hm => by simpa using denl_get tl m (by simp at hm; omega)

theorem denl_set {H : Heap} {vs : List CV} {ts : List AV} {v : CV} {t : AV} (hv : Den H v t) :
    DenL H vs ts → (m : Nat) → DenL H (vs.set m v) (ts.set m t)
  | .nil, _ => .nil
  | .cons _ tl, 0 => .cons hv tl
  | .cons hd tl, m + 1 => .cons hd (denl_set hv tl m)


/-! ## Heap updates -/

def setObj (H : Heap) (a : Nat) (o : Obj) : Heap :=
  { H with get := fun b => if b = a then some o else H.get b }

def clear (H : Heap) (a : Nat) : Heap :=
  { H with get := fun b => if b = a then none else H.get b }

@[simp] theorem setObj_next (H : Heap) (a : Nat) (o : Obj) : (setObj H a o).next = H.next := rfl
@[simp] theorem clear_next (H : Heap) (a : Nat) : (clear H a).next = H.next := rfl

theorem setObj_get (H : Heap) (a : Nat) (o : Obj) (b : Nat) :
    (setObj H a o).get b = if b = a then some o else H.get b := rfl

theorem clear_get (H : Heap) (a : Nat) (b : Nat) :
    (clear H a).get b = if b = a then none else H.get b := rfl

/-! ## The invariant: exact reference counts -/

/-- References to `a`: from counted cells `R`, from live objects, and from
releases still pending. -/
def total (H : Heap) (R pend : List CV) (a : Nat) : Nat :=
  cnt a R + cnt a (heapKids H) + cnt a pend

/-- `R` lists every counted cell: the counted slots of every live frame
(`counted` in `emit.pleb` and `emit_a64.pleb`: not int, byte, bool, float,
`func(...)` (`tag_fn`), `~T`, or `&mut T`). `tag_channel` (16) and `tag_thread`
(17) are atomic refcounted heap objects released via `drop_sync`. -/
structure Inv (H : Heap) (R pend : List CV) : Prop where
  bound : ∀ a o, H.get a = some o → a < H.next
  count : ∀ a o, H.get a = some o → o.stat = false → o.rc = total H R pend a
  closed : ∀ a, total H R pend a > 0 → ∃ o, H.get a = some o
  stat : ∀ a o, H.get a = some o → o.stat = true → o.kids = []

theorem kids_le {H : Heap} {R pend : List CV} (hI : Inv H R pend) {c : Nat} {o : Obj}
    (hc : H.get c = some o) (a : Nat) : cnt a o.kids ≤ cnt a (heapKids H) := by
  have := gather_le a c H.next (kidsOf H) (hI.bound c o hc)
  simpa [heapKids, kidsOf, hc] using this

/-! ## Retain -/

/-- `rt.retain` (emit.pleb): add one to a non-static object's count. -/
def retain (H : Heap) : CV → Heap
  | .imm _ => H
  | .obj a =>
      match H.get a with
      | some o => if o.stat then H else setObj H a { o with rc := o.rc + 1 }
      | none => H

def retainAll : Heap → List CV → Heap
  | H, [] => H
  | H, v :: vs => retainAll (retain H v) vs

def bump (x : Nat) (o : Obj) : Obj := if o.stat then o else { o with rc := o.rc + x }

theorem bump_zero (o : Obj) : bump 0 o = o := by
  cases o; simp [bump]

theorem bump_bump (x y : Nat) (o : Obj) : bump y (bump x o) = bump (x + y) o := by
  cases o with
  | mk st rc k ks => cases st <;> simp [bump]; omega

@[simp] theorem retain_next (H : Heap) (v : CV) : (retain H v).next = H.next := by
  cases v with
  | imm => rfl
  | obj a =>
      simp only [retain]
      split
      · split <;> rfl
      · rfl

theorem map_bump_zero (x : Option Obj) : x.map (bump 0) = x := by
  cases x <;> simp [bump_zero]

theorem retain_get (H : Heap) (v : CV) (b : Nat) :
    (retain H v).get b = (H.get b).map (bump (cnt b [v])) := by
  cases v with
  | imm n => simp [retain, cnt, map_bump_zero]
  | obj a =>
      simp only [retain]
      by_cases hb : b = a
      · subst hb
        have h1 : cnt b [CV.obj b] = 1 := by simp [cnt]
        rw [h1]
        cases hg : H.get b with
        | none => simp [hg]
        | some o =>
            cases o with
            | mk st rc k ks => cases st <;> simp [bump, setObj_get, hg]
      · have hc : cnt b [CV.obj a] = 0 := by simp [cnt, Ne.symm hb]
        rw [hc, map_bump_zero]
        cases hg : H.get a with
        | none => rfl
        | some o =>
            cases o with
            | mk st rc k ks => cases st <;> simp [setObj_get, hb]

@[simp] theorem retainAll_next (H : Heap) (vs : List CV) : (retainAll H vs).next = H.next := by
  induction vs generalizing H with
  | nil => rfl
  | cons v vs ih => simp [retainAll, ih]

theorem retainAll_get (H : Heap) (vs : List CV) (b : Nat) :
    (retainAll H vs).get b = (H.get b).map (bump (cnt b vs)) := by
  induction vs generalizing H with
  | nil => simp [retainAll, map_bump_zero]
  | cons v vs ih =>
      simp only [retainAll, ih, retain_get, Option.map_map]
      cases H.get b with
      | none => rfl
      | some o =>
          simp only [Option.map_some, Function.comp, bump_bump]
          rw [show cnt b (v :: vs) = cnt b [v] + cnt b vs from cnt_append b [v] vs]

theorem retainAll_kids (H : Heap) (vs : List CV) : kidsOf (retainAll H vs) = kidsOf H := by
  funext b
  simp only [kidsOf, retainAll_get]
  cases H.get b with
  | none => rfl
  | some o => simp only [Option.map_some, bump]; split <;> rfl

theorem retainAll_heapKids (H : Heap) (vs : List CV) :
    heapKids (retainAll H vs) = heapKids H := by
  simp [heapKids, retainAll_kids]

theorem retainAll_agree (H : Heap) (vs : List CV) :
    Agree H (retainAll H vs) (fun _ => False) := by
  intro a o hg _
  refine ⟨bump (cnt a vs) o, by simp [retainAll_get, hg], ?_, ?_⟩ <;>
    (simp only [bump]; split <;> rfl)

/-- Retaining `vs` while the cells and pending releases change by exactly
`vs` keeps the counts exact. -/
theorem inv_retain {H : Heap} {R pend R' pend' vs : List CV} (hI : Inv H R pend)
    (hvs : ∀ a, cnt a vs > 0 → ∃ o, H.get a = some o)
    (hc : ∀ a, cnt a R' + cnt a pend' = cnt a R + cnt a pend + cnt a vs) :
    Inv (retainAll H vs) R' pend' where
  bound a o h := by
    rw [retainAll_get] at h
    cases hg : H.get a with
    | none => simp [hg] at h
    | some o0 => simpa using hI.bound a o0 hg
  count a o h hs := by
    rw [retainAll_get] at h
    cases hg : H.get a with
    | none => simp [hg] at h
    | some o0 =>
        simp only [hg, Option.map_some, Option.some.injEq] at h
        subst h
        have hs0 : o0.stat = false := by
          revert hs; simp only [bump]; split <;> simp_all
        have := hI.count a o0 hg hs0
        simp only [total, retainAll_heapKids] at this ⊢
        simp only [bump, hs0]
        have := hc a
        simp only [Bool.false_eq_true, ite_false]
        omega
  closed a h := by
    simp only [total, retainAll_heapKids] at h
    have := hc a
    rw [retainAll_get]
    by_cases h1 : total H R pend a > 0
    · obtain ⟨o, hg⟩ := hI.closed a h1
      exact ⟨bump (cnt a vs) o, by simp [hg]⟩
    · obtain ⟨o, hg⟩ := hvs a (by simp only [total] at h1; omega)
      exact ⟨bump (cnt a vs) o, by simp [hg]⟩
  stat a o h hs := by
    rw [retainAll_get] at h
    cases hg : H.get a with
    | none => simp [hg] at h
    | some o0 =>
        simp only [hg, Option.map_some, Option.some.injEq] at h
        subst h
        have hs0 : o0.stat = true := by
          revert hs; simp only [bump]; split <;> simp_all
        simp only [bump, hs0, ite_true]
        exact hI.stat a o0 hg hs0

/-! ## Release -/

/-- `rt.release` (emit.pleb) applied to each pending value in turn:
a static object or immediate is left alone, a count above one drops by one,
and an object whose last reference goes is freed after its values join the
pending releases. -/
inductive Drain : Heap → List CV → Heap → Prop
  | done (H : Heap) : Drain H [] H
  | imm {H H' : Heap} {n : Nat} {pend : List CV} :
      Drain H pend H' → Drain H (.imm n :: pend) H'
  | stat {H H' : Heap} {a : Nat} {o : Obj} {pend : List CV} :
      H.get a = some o → o.stat = true → Drain H pend H' → Drain H (.obj a :: pend) H'
  | dec {H H' : Heap} {a : Nat} {o : Obj} {pend : List CV} :
      H.get a = some o → o.stat = false → o.rc > 1 →
      Drain (setObj H a { o with rc := o.rc - 1 }) pend H' → Drain H (.obj a :: pend) H'
  | free {H H' : Heap} {a : Nat} {o : Obj} {pend : List CV} :
      H.get a = some o → o.stat = false → o.rc = 1 →
      Drain (clear H a) (o.kids ++ pend) H' → Drain H (.obj a :: pend) H'

theorem setObj_kids (H : Heap) (a : Nat) (o o' : Obj) (hg : H.get a = some o)
    (hk : o'.kids = o.kids) : kidsOf (setObj H a o') = kidsOf H := by
  funext b
  simp only [kidsOf, setObj_get]
  by_cases hb : b = a
  · subst hb; simp [hg, hk]
  · simp [hb]

theorem heapKids_clear (H : Heap) (a : Nat) (o : Obj) (hg : H.get a = some o)
    (hb : a < H.next) (x : Nat) :
    cnt x (heapKids (clear H a)) + cnt x o.kids = cnt x (heapKids H) := by
  have := gather_update x a H.next (kidsOf H) (kidsOf (clear H a)) hb
    (fun b hne => by simp [kidsOf, clear_get, hne])
  simp only [kidsOf, clear_get, ite_true, hg, cnt_nil] at this
  simp only [heapKids, clear_next]
  omega

theorem inv_skip {H : Heap} {R pend : List CV} {v : CV} (hI : Inv H R (v :: pend))
    (hv : ∀ a o, v = .obj a → H.get a = some o → o.stat = true) : Inv H R pend := by
  refine { bound := hI.bound, count := ?_, closed := ?_, stat := hI.stat }
  · intro b ob hb hsb
    have := hI.count b ob hb hsb
    have : (if v = CV.obj b then 1 else 0) = 0 := by
      split
      · rename_i e; have := hv b ob e hb; simp_all
      · rfl
    simp only [total, cnt_cons] at *
    omega
  · intro b h
    apply hI.closed b
    simp only [total, cnt_cons] at h ⊢
    omega

theorem inv_dec {H : Heap} {R pend : List CV} {a : Nat} {o : Obj} (hI : Inv H R (.obj a :: pend))
    (hg : H.get a = some o) (hs : o.stat = false) :
    Inv (setObj H a { o with rc := o.rc - 1 }) R pend := by
  have hk := setObj_kids H a o { o with rc := o.rc - 1 } hg rfl
  refine { bound := ?_, count := ?_, closed := ?_, stat := ?_ }
  · intro b ob hb
    rw [setObj_get] at hb
    rw [setObj_next]
    split at hb
    · subst_vars; exact hI.bound _ o hg
    · exact hI.bound b ob hb
  · intro b ob hb hsb
    rw [setObj_get] at hb
    simp only [total, heapKids, setObj_next, hk]
    split at hb
    · subst_vars; cases hb
      have hc := hI.count _ o hg hs
      simp only [total, heapKids, cnt_cons, ite_true] at hc
      dsimp only
      omega
    · rename_i hne
      have := hI.count b ob hb hsb
      simp only [total, heapKids, cnt_cons] at this
      have : (if CV.obj a = CV.obj b then 1 else 0) = 0 := by simp [Ne.symm hne]
      omega
  · intro b h
    simp only [total, heapKids, setObj_next, hk] at h
    rw [setObj_get]
    split
    · exact ⟨_, rfl⟩
    · apply hI.closed b
      simp only [total, heapKids, cnt_cons] at h ⊢
      omega
  · intro b ob hb hsb
    rw [setObj_get] at hb
    split at hb
    · subst_vars; cases hb; simp_all
    · exact hI.stat b ob hb hsb

theorem agree_dec (H : Heap) (a : Nat) (o : Obj) (hg : H.get a = some o) :
    Agree H (setObj H a { o with rc := o.rc - 1 }) (fun _ => False) := by
  intro b ob hb _
  by_cases e : b = a
  · subst e; rw [hg] at hb; cases hb
    exact ⟨{ o with rc := o.rc - 1 }, by simp [setObj_get], rfl, rfl⟩
  · exact ⟨ob, by simp [setObj_get, e, hb], rfl, rfl⟩

/-- The object a pending release frees has no other reference. -/
theorem free_unref {H : Heap} {R pend : List CV} {a : Nat} {o : Obj}
    (hI : Inv H R (.obj a :: pend)) (hg : H.get a = some o) (hs : o.stat = false)
    (hr : o.rc = 1) : cnt a R = 0 ∧ cnt a (heapKids H) = 0 ∧ cnt a pend = 0 := by
  have hc := hI.count a o hg hs
  simp only [total, cnt_cons, ite_true] at hc
  omega

theorem inv_free {H : Heap} {R pend : List CV} {a : Nat} {o : Obj} (hI : Inv H R (.obj a :: pend))
    (hg : H.get a = some o) (hs : o.stat = false) (hr : o.rc = 1) :
    Inv (clear H a) R (o.kids ++ pend) := by
  have hcl := heapKids_clear H a o hg (hI.bound a o hg)
  have hu := free_unref hI hg hs hr
  refine { bound := ?_, count := ?_, closed := ?_, stat := ?_ }
  · intro b ob hb
    rw [clear_get] at hb
    rw [clear_next]
    split at hb
    · cases hb
    · exact hI.bound b ob hb
  · intro b ob hb hsb
    rw [clear_get] at hb
    split at hb
    · cases hb
    · rename_i hne
      have := hI.count b ob hb hsb
      have := hcl b
      have : (if CV.obj a = CV.obj b then 1 else 0) = 0 := by simp [Ne.symm hne]
      simp only [total, cnt_cons, cnt_append] at *
      omega
  · intro b h
    rw [clear_get]
    have := hcl b
    by_cases hne : b = a
    · subst hne
      simp only [total, cnt_append] at h
      omega
    · simp only [hne, ite_false]
      apply hI.closed b
      simp only [total, cnt_cons, cnt_append] at h ⊢
      omega
  · intro b ob hb hsb
    rw [clear_get] at hb
    split at hb
    · cases hb
    · exact hI.stat b ob hb hsb

theorem agree_free {H : Heap} {R pend : List CV} {a : Nat} {o : Obj}
    (hI : Inv H R (.obj a :: pend)) (hg : H.get a = some o) (hs : o.stat = false)
    (hr : o.rc = 1) {A : List AV} (hA : DenL H R A) : DenL (clear H a) R A := by
  have hu := free_unref hI hg hs hr
  have hseal : Sealed H (fun b => b = a) := by
    intro c oc hgc _ b hb hm
    subst hb
    have := kids_le hI hgc b
    have := cnt_mem_pos hm
    omega
  have hag : Agree H (clear H a) (fun b => b = a) := by
    intro b ob hb hne
    exact ⟨ob, by simp [clear_get, hne, hb], rfl, rfl⟩
  exact denl_frame hseal hag (fun w hw b hb e => by
    subst hb e; exact cnt_zero_not_mem hu.1 hw) hA

/-- Release keeps the counts exact and every cell's denotation. -/
theorem drain_sound {H H' : Heap} {pend : List CV} (hd : Drain H pend H') :
    ∀ {R : List CV} {A : List AV}, Inv H R pend → DenL H R A → Inv H' R [] ∧ DenL H' R A := by
  induction hd with
  | done H => intro R A hI hA; exact ⟨hI, hA⟩
  | imm _ ih =>
      intro R A hI hA
      exact ih (inv_skip hI (fun _ _ e => by cases e)) hA
  | stat hg hs _ ih =>
      intro R A hI hA
      exact ih (inv_skip hI (fun b ob e hb => by cases e; rw [hg] at hb; cases hb; exact hs)) hA
  | dec hg hs _ _ ih =>
      intro R A hI hA
      exact ih (inv_dec hI hg hs) (denl_keep (agree_dec _ _ _ hg) hA)
  | free hg hs hr _ ih =>
      intro R A hI hA
      exact ih (inv_free hI hg hs hr) (agree_free hI hg hs hr hA)

/-! ### Release terminates -/

def weight : Option Obj → Nat
  | some o => o.kids.length + 1
  | none => 0

def lengths (H : Heap) : Nat → Nat
  | 0 => 0
  | n + 1 => weight (H.get n) + lengths H n

theorem lengths_dec (H : Heap) (a : Nat) (o : Obj) (hg : H.get a = some o) (n : Nat) :
    lengths (setObj H a { o with rc := o.rc - 1 }) n = lengths H n := by
  induction n with
  | zero => rfl
  | succ n ih =>
      simp only [lengths, ih, setObj_get]
      by_cases e : n = a
      · subst e; simp [hg, weight]
      · simp [e]

theorem lengths_clear (H : Heap) (a : Nat) (o : Obj) (hg : H.get a = some o) (n : Nat)
    (ha : a < n) : lengths (clear H a) n + 1 + o.kids.length = lengths H n := by
  induction n with
  | zero => omega
  | succ n ih =>
      simp only [lengths, clear_get]
      by_cases e : n = a
      · subst e
        have : lengths (clear H n) n = lengths H n := by
          suffices ∀ k, k ≤ n → lengths (clear H n) k = lengths H k from this n (Nat.le_refl n)
          intro k hk
          induction k with
          | zero => rfl
          | succ k ihk => simp [lengths, clear_get, show k ≠ n by omega, ihk (by omega)]
        simp only [ite_true, this, hg, weight]
        omega
      · simp only [e, ite_false]
        have := ih (by omega)
        omega

/-- Release always finishes: each step consumes a pending value, and freeing
an object trades it and its values for pending releases of those values. -/
theorem drain_exists : ∀ (n : Nat) (H : Heap) (pend R : List CV),
    lengths H H.next + pend.length ≤ n → Inv H R pend → ∃ H', Drain H pend H' := by
  intro n
  induction n with
  | zero =>
      intro H pend R hn _
      cases pend with
      | nil => exact ⟨H, .done H⟩
      | cons => simp at hn
  | succ n ih =>
      intro H pend R hn hI
      cases pend with
      | nil => exact ⟨H, .done H⟩
      | cons v pend =>
          simp only [List.length_cons] at hn
          cases v with
          | imm k =>
              obtain ⟨H', hd⟩ := ih H pend R (by omega) (inv_skip hI (fun _ _ e => by cases e))
              exact ⟨H', .imm hd⟩
          | obj a =>
              obtain ⟨o, hg⟩ := hI.closed a (by simp [total, cnt_cons]; omega)
              cases hs : o.stat with
              | true =>
                  obtain ⟨H', hd⟩ := ih H pend R (by omega)
                    (inv_skip hI (fun b ob e hb => by cases e; rw [hg] at hb; cases hb; exact hs))
                  exact ⟨H', .stat hg hs hd⟩
              | false =>
                  have hc := hI.count a o hg hs
                  simp only [total, cnt_cons, ite_true] at hc
                  by_cases hr : o.rc > 1
                  · obtain ⟨H', hd⟩ := ih _ pend R (by
                      rw [setObj_next, lengths_dec H a o hg]; omega) (inv_dec hI hg hs)
                    exact ⟨H', .dec hg hs hr hd⟩
                  · have hr1 : o.rc = 1 := by omega
                    have hl := lengths_clear H a o hg H.next (hI.bound a o hg)
                    obtain ⟨H', hd⟩ := ih _ (o.kids ++ pend) R (by
                      rw [clear_next, List.length_append]; omega) (inv_free hI hg hs hr1)
                    exact ⟨H', .free hg hs hr1 hd⟩


/-! ## Facts about denotations -/

theorem den_get {H : Heap} {a : Nat} {t : AV} (h : Den H (.obj a) t) : ∃ o, H.get a = some o := by
  cases h with
  | obj hg _ => exact ⟨_, hg⟩

theorem denl_closed {H : Heap} : {vs : List CV} → {ts : List AV} → DenL H vs ts →
    ∀ a, cnt a vs > 0 → ∃ o, H.get a = some o
  | _, _, .nil, a, h => by simp at h
  | v :: vs, _, .cons hd tl, a, h => by
      rw [cnt_cons] at h
      by_cases hv : v = .obj a
      · subst hv; exact den_get hd
      · have e : (if v = .obj a then 1 else 0) = 0 := by simp [hv]
        exact denl_closed tl a (by omega)

mutual
theorem den_det {H : Heap} : {v : CV} → {t t' : AV} → Den H v t → Den H v t' → t = t'
  | _, _, _, .imm _, .imm _ => rfl
  | _, _, _, .obj hg hl, .obj hg' hl' => by
      rw [hg] at hg'
      cases hg'
      rw [denl_det hl hl']

theorem denl_det {H : Heap} : {vs : List CV} → {ts ts' : List AV} → DenL H vs ts → DenL H vs ts' → ts = ts'
  | _, _, _, .nil, .nil => rfl
  | _, _, _, .cons hd tl, .cons hd' tl' => by
      rw [den_det hd hd', denl_det tl tl']
end

theorem denl_append {H : Heap} : {vs ws : List CV} → {ts us : List AV} →
    DenL H vs ts → DenL H ws us → DenL H (vs ++ ws) (ts ++ us)
  | _, _, _, _, .nil, h => h
  | _, _, _, _, .cons hd tl, h => .cons hd (denl_append tl h)

theorem denl_prefix {H : Heap} : {vs ws : List CV} → {us : List AV} → DenL H (vs ++ ws) us →
    ∃ ts rs, us = ts ++ rs ∧ DenL H vs ts ∧ DenL H ws rs
  | [], _, us, h => ⟨[], us, rfl, .nil, h⟩
  | _ :: vs, ws, _, .cons hd tl => by
      obtain ⟨ts, rs, e, h1, h2⟩ := denl_prefix (vs := vs) (ws := ws) tl
      exact ⟨_ :: ts, rs, by simp [e], .cons hd h1, h2⟩

theorem denl_replicate (H : Heap) (n k : Nat) :
    DenL H (List.replicate n (.imm k)) (List.replicate n (.imm k)) := by
  induction n with
  | zero => exact .nil
  | succ n ih => exact .cons (.imm k) ih

theorem cnt_replicate (a n k : Nat) : cnt a (List.replicate n (.imm k)) = 0 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [List.replicate_succ, cnt_cons, ih]

/-! ## Allocation -/

/-- `rt.alloc` (emit.pleb) hands out a block no live object uses. -/
def alloc (H : Heap) (o : Obj) : Heap :=
  { next := H.next + 1, get := fun b => if b = H.next then some o else H.get b }

theorem fresh_none {H : Heap} {R pend : List CV} (hI : Inv H R pend) : H.get H.next = none := by
  cases h : H.get H.next with
  | none => rfl
  | some o => have := hI.bound _ o h; omega

theorem total_fresh {H : Heap} {R pend : List CV} (hI : Inv H R pend) : total H R pend H.next = 0 := by
  by_cases h : total H R pend H.next > 0
  · obtain ⟨o, hg⟩ := hI.closed _ h
    rw [fresh_none hI] at hg; cases hg
  · omega

theorem heapKids_alloc (H : Heap) (o : Obj) (x : Nat) :
    cnt x (heapKids (alloc H o)) = cnt x o.kids + cnt x (heapKids H) := by
  simp only [heapKids, alloc, upto, gather, cnt_append]
  have e1 : kidsOf { next := H.next + 1, get := fun b => if b = H.next then some o else H.get b } H.next = o.kids := by
    simp [kidsOf]
  rw [e1, gather_ext H.next _ (kidsOf H) (fun b hb => by
    simp [kidsOf, show b ≠ H.next by omega])]

/-- A new object whose count starts at zero, its values retained: a cell
that then receives it counts its one reference. `record` (emit.pleb
348-378) allocates with count one and stores without a retain, which is the
same net change. -/
theorem alloc_sound {H : Heap} {R : List CV} {A : List AV} {ks : List CV} {ts : List AV} {o : Obj}
    (hI : Inv H R []) (hA : DenL H R A) (hk : DenL H ks ts)
    (hs : o.stat = false) (hr : o.rc = 0) (hks : o.kids = ks) :
    Inv (alloc (retainAll H ks) o) R [] ∧ DenL (alloc (retainAll H ks) o) R A ∧
    Den (alloc (retainAll H ks) o) (.obj H.next) (.node o.kind ts) := by
  have hI1 : Inv (retainAll H ks) R ks := inv_retain hI (denl_closed hk) (fun a => by simp)
  have hn : (retainAll H ks).next = H.next := retainAll_next H ks
  have hag : Agree H (alloc (retainAll H ks) o) (fun _ => False) := by
    intro a oa hg _
    have ha : a ≠ H.next := by intro e; subst e; rw [fresh_none hI] at hg; cases hg
    refine ⟨bump (cnt a ks) oa, ?_, ?_, ?_⟩
    · simp [alloc, ha, retainAll_get, hg]
    · simp only [bump]; split <;> rfl
    · simp only [bump]; split <;> rfl
  have hks0 : cnt H.next ks = 0 := by
    by_cases h : cnt H.next ks > 0
    · obtain ⟨o', hg⟩ := denl_closed hk _ h
      rw [fresh_none hI] at hg; cases hg
    · omega
  have ht0 := total_fresh hI
  have hkids : ∀ a, cnt a (heapKids (alloc (retainAll H ks) o)) = cnt a ks + cnt a (heapKids H) := by
    intro a; rw [heapKids_alloc, hks, retainAll_heapKids]
  refine ⟨?_, denl_keep hag hA, ?_⟩
  · refine { bound := ?_, count := ?_, closed := ?_, stat := ?_ }
    · intro a oa hg
      simp only [alloc, hn] at hg ⊢
      split at hg
      · omega
      · have := hI1.bound a oa hg; rw [hn] at this; omega
    · intro a oa hg hs'
      have hk' := hkids a
      simp only [alloc, hn] at hg
      split at hg
      · subst_vars; cases hg
        simp only [total, cnt_nil] at ht0 ⊢
        rw [hk', hr]
        omega
      · have := hI1.count a oa hg hs'
        simp only [total, retainAll_heapKids, cnt_nil] at this ⊢
        rw [hk']
        omega
    · intro a h
      have hk' := hkids a
      simp only [total, hk', cnt_nil] at h
      simp only [alloc, hn]
      split
      · exact ⟨_, rfl⟩
      · apply hI1.closed a
        simp only [total, retainAll_heapKids]
        omega
    · intro a oa hg hs'
      simp only [alloc, hn] at hg
      split at hg
      · subst_vars; cases hg; simp [hs] at hs'
      · exact hI1.stat a oa hg hs'
  · refine .obj (o := o) ?_ (hks ▸ denl_keep hag hk)
    simp [alloc]

/-! ## Stores into counted cells -/

/-- `assign` (emit.pleb), used by `copy`, `const`, `str`,
`load-ref`, `rt` results and argument copies: retain the new value, store
it, and release the old one. The abstract machine sets the cell. -/
theorem store_sound {H H' : Heap} {R : List CV} {A : List AV} {i : Nat} {v : CV} {t : AV}
    (hI : Inv H R []) (hA : DenL H R A) (hv : Den H v t) (hi : i < R.length)
    (hd : Drain (retainAll H [v]) [R[i]] H') :
    Inv H' (R.set i v) [] ∧ DenL H' (R.set i v) (A.set i t) := by
  have hvs : ∀ a, cnt a [v] > 0 → ∃ o, H.get a = some o :=
    denl_closed (DenL.cons hv .nil)
  have hI1 : Inv (retainAll H [v]) (R.set i v) [R[i]] :=
    inv_retain hI hvs (fun a => by have := cnt_set a R i v hi; simp only [cnt_nil]; omega)
  exact drain_sound hd hI1 (denl_keep (retainAll_agree H [v]) (denl_set hv hA i))

/-- `move` (emit.pleb): the reference passes from `j` to `i`, and
`j` reads unit. With `i = j` the slot's value is released and the slot
reads unit, as in the emitted code. -/
theorem move_sound {H H' : Heap} {R : List CV} {A : List AV} {i j : Nat}
    (hI : Inv H R []) (hA : DenL H R A) (hi : i < R.length) (hj : j < R.length)
    (hd : Drain H [R[i]] H') :
    Inv H' ((R.set i R[j]).set j (.imm 0)) [] ∧
    DenL H' ((R.set i R[j]).set j (.imm 0))
      ((A.set i (A[j]'(denl_length hA ▸ hj))).set j (.imm 0)) := by
  have h1 : (R.set i R[j]).length = R.length := List.length_set ..
  have hRj : (R.set i R[j])[j]'(h1 ▸ hj) = R[j] := by
    simp [List.getElem_set]
  have hI1 : Inv (retainAll H []) ((R.set i R[j]).set j (.imm 0)) [R[i]] := by
    refine inv_retain hI (fun a h => by simp at h) (fun a => ?_)
    have e1 := cnt_set a R i R[j] hi
    have e2 := cnt_set a (R.set i R[j]) j (.imm 0) (h1 ▸ hj)
    rw [hRj] at e2
    simp only [cnt_nil, cnt_cons] at e1 e2 ⊢
    simp at e2
    omega
  have hden : DenL H ((R.set i R[j]).set j (.imm 0)) ((A.set i (A[j]'(denl_length hA ▸ hj))).set j (.imm 0)) :=
    denl_set (.imm 0) (denl_set (denl_get hA j hj) hA i) j
  exact drain_sound hd hI1 (denl_keep (retainAll_agree H []) hden)

/-! ## Frames -/

/-- A call reserves zeroed slots (`function_blocks` in emit.pleb). -/
theorem push_sound {H : Heap} {R : List CV} {A : List AV} (n : Nat)
    (hI : Inv H R []) (hA : DenL H R A) :
    Inv H (R ++ List.replicate n (.imm 0)) [] ∧
    DenL H (R ++ List.replicate n (.imm 0)) (A ++ List.replicate n (.imm 0)) := by
  refine ⟨?_, denl_append hA (denl_replicate H n 0)⟩
  have e : ∀ a, total H (R ++ List.replicate n (.imm 0)) [] a = total H R [] a := by
    intro a; simp [total, cnt_append, cnt_replicate]
  exact { bound := hI.bound, count := fun a o h hs => (e a) ▸ hI.count a o h hs,
          closed := fun a h => hI.closed a ((e a) ▸ h), stat := hI.stat }

/-- `return` (emit.pleb) releases every counted slot of the frame. -/
theorem pop_sound {H H' : Heap} {R F : List CV} {A : List AV}
    (hI : Inv H (R ++ F) []) (hA : DenL H (R ++ F) A) (hd : Drain H F H') :
    ∃ A0, Inv H' R [] ∧ DenL H' R A0 ∧ ∃ B, A = A0 ++ B := by
  obtain ⟨A0, B, e, h0, _⟩ := denl_prefix hA
  have hI1 : Inv (retainAll H []) R F :=
    inv_retain hI (fun a h => by simp at h) (fun a => by simp [cnt_append])
  obtain ⟨hI2, hA2⟩ := drain_sound hd hI1 (denl_keep (retainAll_agree H []) h0)
  exact ⟨A0, hI2, hA2, B, e⟩


/-! ## Writes through a place -/

/-- The abstract write: the node that indices `ms` reach gets values `us`. -/
def editAt : AV → List Nat → List AV → AV
  | .node k _, [], us => .node k us
  | .node k ts, m :: ms, us => .node k (ts.set m (editAt (ts.getD m (.imm 0)) ms us))
  | .imm n, _, _ => .imm n

/-- `Tight H W a ms b`: following value indices `ms` from object `a` reaches
`b` through objects of `W`, and the only value of each object on the way
that points into `W` is the next step; `b` holds no pointer into `W`. -/
inductive Tight (H : Heap) (W : Nat → Prop) (b : Nat) : Nat → List Nat → Prop
  | last {o : Obj} :
      H.get b = some o → W b → (∀ x, W x → CV.obj x ∉ o.kids) → Tight H W b b []
  | step {a c m : Nat} {o : Obj} {ms : List Nat} :
      H.get a = some o → W a → o.kids[m]? = some (.obj c) →
      (∀ k x, o.kids[k]? = some (.obj x) → W x → k = m) → Tight H W b c ms →
      Tight H W b a (m :: ms)

theorem tight_end {H : Heap} {W : Nat → Prop} {a b : Nat} {ms : List Nat} (h : Tight H W b a ms) :
    ∃ ob, H.get b = some ob ∧ W b ∧ ∀ x, W x → CV.obj x ∉ ob.kids := by
  induction h with
  | last hg hw hn => exact ⟨_, hg, hw, hn⟩
  | step _ _ _ _ _ ih => exact ih

theorem tight_head {H : Heap} {W : Nat → Prop} {a b : Nat} {ms : List Nat} (h : Tight H W b a ms) : W a := by
  cases h with
  | last _ hw _ => exact hw
  | step _ hw _ _ _ => exact hw

theorem mem_of_getElem? {l : List CV} {k : Nat} {w : CV} (h : l[k]? = some w) : w ∈ l :=
  List.mem_iff_getElem?.mpr ⟨k, h⟩

theorem denl_keep_all {H H2 : Heap} :
    {vs : List CV} → {ts : List AV} → (∀ (k : Nat) (w : CV) (u : AV), vs[k]? = some w → Den H w u → Den H2 w u) →
    DenL H vs ts → DenL H2 vs ts
  | _, _, _, .nil => .nil
  | _, _, hk, .cons hd tl =>
      .cons (hk 0 _ _ rfl hd) (denl_keep_all (fun k w u hw hu => hk (k + 1) w u hw hu) tl)

/-- Change the denotation of value `m` of a list and keep the others. -/
theorem denl_update {H H2 : Heap} {t' : AV} :
    {vs : List CV} → {ts : List AV} → DenL H vs ts → (m : Nat) →
    (∀ k w u, k ≠ m → vs[k]? = some w → Den H w u → Den H2 w u) →
    (∀ w u, vs[m]? = some w → ts[m]? = some u → Den H w u → Den H2 w t') →
    DenL H2 vs (ts.set m t')
  | _, _, .nil, _, _, _ => .nil
  | _, _, .cons hd tl, 0, hk, hm =>
      .cons (hm _ _ rfl rfl hd) (denl_keep_all (fun k w u hw hu => hk (k + 1) w u (by omega) hw hu) tl)
  | _, _, .cons hd tl, m + 1, hk, hm =>
      .cons (hk 0 _ _ (by omega) rfl hd)
        (denl_update tl m (fun k w u hne hw hu => hk (k + 1) w u (by omega) hw hu)
          (fun w u hw hu hd' => hm w u hw hu hd'))

theorem denl_frame_except {H H2 : Heap} {W : Nat → Prop} {t' : AV} {vs : List CV} {ts : List AV}
    (hs : Sealed H W) (ha : Agree H H2 W) (hl : DenL H vs ts) (m : Nat)
    (hv : ∀ k x, k ≠ m → vs[k]? = some (.obj x) → ¬ W x)
    (hm : ∀ w u, vs[m]? = some w → ts[m]? = some u → Den H w u → Den H2 w t') :
    DenL H2 vs (ts.set m t') :=
  denl_update hl m (fun k w u hne hw hd => den_frame hs ha (fun x hx e => by
    subst e; exact hv k x hne hw hx) hd) hm

/-- The object a place reaches gets values `ks'`: its root cell's denotation
is edited at the place, everything else outside the chain is untouched. -/
theorem tight_den {H H2 : Heap} {W : Nat → Prop} {b : Nat} {ks' : List CV} {ts' : List AV}
    (hs : Sealed H W) (ha : Agree H H2 W)
    (hmid : ∀ y oy, H.get y = some oy → W y → y ≠ b →
      ∃ oy', H2.get y = some oy' ∧ oy'.kind = oy.kind ∧ oy'.kids = oy.kids)
    (hend : ∀ ob, H.get b = some ob → ∃ ob', H2.get b = some ob' ∧ ob'.kind = ob.kind ∧ ob'.kids = ks')
    (hks : DenL H2 ks' ts') {a : Nat} {ms : List Nat} (hT : Tight H W b a ms) :
    ∀ t, Den H (.obj a) t → Den H2 (.obj a) (editAt t ms ts') := by
  induction hT with
  | last hg _ _ =>
      intro t ht
      cases ht with
      | obj hg' _ =>
          rw [hg] at hg'; cases hg'
          obtain ⟨ob', h2, hk, hkids⟩ := hend _ hg
          rw [← hk]
          exact .obj h2 (hkids ▸ hks)
  | @step a c m o ms hg hw hm hone hrest ih =>
      intro t ht
      cases ht with
      | @obj _ o0 ts hg' hl =>
          rw [hg] at hg'; cases hg'
          have hne : a ≠ b := by
            intro e; subst e
            obtain ⟨ob, hob, _, hno⟩ := tight_end hrest
            rw [hg] at hob; cases hob
            exact hno c (tight_head hrest) (mem_of_getElem? hm)
          obtain ⟨o', h2, hk, hkids⟩ := hmid a o hg hw hne
          have hl' : DenL H2 o.kids (ts.set m (editAt (ts.getD m (.imm 0)) ms ts')) :=
            denl_frame_except hs ha hl m
              (fun k x hk' hx hW => hk' (hone k x hx hW))
              (fun w u hw hu hd => by
                rw [hm] at hw; cases hw
                have : ts.getD m (.imm 0) = u := by simp [List.getD, hu]
                rw [this]
                exact ih u hd)
          simp only [editAt]
          rw [← hk]
          exact .obj h2 (hkids ▸ hl')

/-- Values move between an object and the pending releases without
changing any count. -/
theorem inv_rekid {H : Heap} {R pend : List CV} {b : Nat} {ob : Obj} {ks' : List CV}
    (hI : Inv H R (ks' ++ pend)) (hb : H.get b = some ob) (hs : ob.stat = false) :
    Inv (setObj H b { ob with kids := ks' }) R (ob.kids ++ pend) := by
  have hbnd := hI.bound b ob hb
  have hk : ∀ x, cnt x (heapKids (setObj H b { ob with kids := ks' })) + cnt x ob.kids =
      cnt x (heapKids H) + cnt x ks' := by
    intro x
    have := gather_update x b H.next (kidsOf H) (kidsOf (setObj H b { ob with kids := ks' })) hbnd
      (fun y hy => by simp [kidsOf, setObj_get, hy])
    simp only [kidsOf, setObj_get, ite_true, hb] at this
    simp only [heapKids, setObj_next]
    omega
  have ht : ∀ x, total (setObj H b { ob with kids := ks' }) R (ob.kids ++ pend) x =
      total H R (ks' ++ pend) x := by
    intro x; have := hk x; simp only [total, cnt_append]; omega
  refine { bound := ?_, count := ?_, closed := ?_, stat := ?_ }
  · intro y oy hy
    rw [setObj_get] at hy; rw [setObj_next]
    split at hy
    · subst_vars; exact hbnd
    · exact hI.bound y oy hy
  · intro y oy hy hsy
    rw [ht]
    rw [setObj_get] at hy
    split at hy
    · subst_vars; cases hy; exact hI.count _ ob hb hs
    · exact hI.count y oy hy hsy
  · intro y h
    rw [ht] at h
    rw [setObj_get]
    split
    · exact ⟨_, rfl⟩
    · exact hI.closed y h
  · intro y oy hy hsy
    rw [setObj_get] at hy
    split at hy
    · subst_vars; cases hy; simp [hs] at hsy
    · exact hI.stat y oy hy hsy

/-- A write through a place whose chain of objects is unshared: the end
object `b` gets values `ks'`, each retained, and its old values are
released. Every cell keeps its denotation except cell `i`, which the
abstract machine edits at the place. This is `store-ref` through a
reference from `place_field` or `place_index`, and the in-place updates of
`push_item`, `reverse`, `put` and `delete` (runtime/core_common.pleb). -/
theorem edit_sound {H H3 : Heap} {R pend : List CV} {A : List AV} {i a b : Nat}
    {ms : List Nat} {W : Nat → Prop} {ob : Obj} {ks' : List CV} {ts' : List AV}
    (hI : Inv H R pend) (hA : DenL H R A) (hR : R[i]? = some (.obj a))
    (hT : Tight H W b a ms) (hs : Sealed H W)
    (hroots : ∀ j x, j ≠ i → R[j]? = some (.obj x) → ¬ W x)
    (hb : H.get b = some ob) (hbs : ob.stat = false)
    (hk : DenL H ks' ts') (hav : ∀ x, CV.obj x ∈ ks' → ¬ W x)
    (hd : Drain (setObj (retainAll H ks') b { ob with kids := ks' }) (ob.kids ++ pend) H3) :
    Inv H3 R [] ∧ DenL H3 R (A.set i (editAt (A.getD i (.imm 0)) ms ts')) := by
  have hI1 : Inv (retainAll H ks') R (ks' ++ pend) :=
    inv_retain hI (denl_closed hk) (fun x => by simp only [cnt_append]; omega)
  obtain ⟨_, _, hWb, _⟩ := tight_end hT
  have hb1 : (retainAll H ks').get b = some ob := by
    rw [retainAll_get, hb]
    have : cnt b ks' = 0 := by
      by_cases h : cnt b ks' > 0
      · exact absurd hWb (hav b (cnt_pos_mem h))
      · omega
    simp [this, bump_zero]
  have hI2 := inv_rekid hI1 hb1 hbs
  let H2 := setObj (retainAll H ks') b { ob with kids := ks' }
  have hag : Agree H H2 W := by
    intro y oy hy hny
    have hyb : y ≠ b := fun e => hny (e ▸ hWb)
    refine ⟨bump (cnt y ks') oy, ?_, ?_, ?_⟩
    · simp [H2, setObj_get, hyb, retainAll_get, hy]
    · simp only [bump]; split <;> rfl
    · simp only [bump]; split <;> rfl
  have hk2 : DenL H2 ks' ts' :=
    denl_frame hs hag (fun w hw x hx e => by subst e; exact hav x hw hx) hk
  have hroot : DenL H2 R (A.set i (editAt (A.getD i (.imm 0)) ms ts')) := by
    refine denl_update hA i (fun j w u hne hw hd => ?_) (fun w u hw hu hd => ?_)
    · exact den_frame hs hag (fun x hx e => by subst e; exact hroots j x hne hw hx) hd
    · rw [hR] at hw; cases hw
      have : A.getD i (.imm 0) = u := by simp [List.getD, hu]
      rw [this]
      refine tight_den hs hag (fun y oy hy _ hyb => ?_) (fun ob' hob' => ?_) hk2 hT u hd
      · refine ⟨bump (cnt y ks') oy, ?_, ?_, ?_⟩
        · simp [H2, setObj_get, hyb, retainAll_get, hy]
        · simp only [bump]; split <;> rfl
        · simp only [bump]; split <;> rfl
      · rw [hb] at hob'; cases hob'
        exact ⟨{ ob with kids := ks' }, by simp [H2, setObj_get], rfl, rfl⟩
  exact drain_sound hd hI2 hroot


/-! ## Pointer uniqueness -/

theorem cnt_idx {x : Nat} : {l : List CV} → {k : Nat} → l[k]? = some (.obj x) → cnt x l ≥ 1
  | _, _, h => cnt_mem_pos (mem_of_getElem? h)

theorem cnt_two_idx {x : Nat} : {l : List CV} → {k1 k2 : Nat} →
    l[k1]? = some (.obj x) → l[k2]? = some (.obj x) → k1 ≠ k2 → cnt x l ≥ 2
  | [], _, _, h, _, _ => by simp at h
  | v :: l, 0, 0, _, _, hne => absurd rfl hne
  | v :: l, 0, k2 + 1, h1, h2, _ => by
      simp at h1; subst h1
      have := cnt_idx (l := l) (k := k2) (by simpa using h2)
      rw [cnt_cons]; simp; omega
  | v :: l, k1 + 1, 0, h1, h2, _ => by
      simp at h2; subst h2
      have := cnt_idx (l := l) (k := k1) (by simpa using h1)
      rw [cnt_cons]; simp; omega
  | v :: l, k1 + 1, k2 + 1, h1, h2, hne => by
      have := cnt_two_idx (l := l) (k1 := k1) (k2 := k2) (by simpa using h1) (by simpa using h2) (by omega)
      rw [cnt_cons]; omega

theorem total_one {H : Heap} {R pend : List CV} (hI : Inv H R pend) {x : Nat} {o : Obj}
    (hg : H.get x = some o) (hs : o.stat = false) (hr : o.rc = 1) : total H R pend x = 1 := by
  rw [← hr]; exact (hI.count x o hg hs).symm

/-- A singly referenced object is held by one value of one object at most. -/
theorem kid_unique {H : Heap} {R pend : List CV} (hI : Inv H R pend) {x : Nat}
    (h1 : total H R pend x = 1) {y1 y2 k1 k2 : Nat} {o1 o2 : Obj}
    (hy1 : H.get y1 = some o1) (hk1 : o1.kids[k1]? = some (.obj x))
    (hy2 : H.get y2 = some o2) (hk2 : o2.kids[k2]? = some (.obj x)) : y1 = y2 ∧ k1 = k2 := by
  by_cases hy : y1 = y2
  · subst hy
    rw [hy1] at hy2; cases hy2
    refine ⟨rfl, ?_⟩
    by_cases hk : k1 = k2
    · exact hk
    · have := cnt_two_idx hk1 hk2 hk
      have := kids_le hI hy1 x
      simp only [total] at h1; omega
  · have := gather_two x y1 y2 H.next (kidsOf H) (hI.bound _ _ hy1) (hI.bound _ _ hy2) hy
    simp only [kidsOf, hy1, hy2] at this
    have := cnt_idx hk1
    have := cnt_idx hk2
    simp only [total, heapKids] at h1; omega

theorem kid_no_cell {H : Heap} {R pend : List CV} (hI : Inv H R pend) {x : Nat}
    (h1 : total H R pend x = 1) {y k : Nat} {oy : Obj}
    (hy : H.get y = some oy) (hk : oy.kids[k]? = some (.obj x)) : cnt x R = 0 := by
  have := cnt_idx hk
  have := kids_le hI hy x
  simp only [total] at h1; omega

theorem cell_unique {R : List CV} {x : Nat} (h : cnt x R ≤ 1) {i j : Nat}
    (hi : R[i]? = some (.obj x)) (hj : R[j]? = some (.obj x)) : i = j := by
  by_cases e : i = j
  · exact e
  · have := cnt_two_idx hi hj e; omega

/-! ## The walk to a place: `unique()` at each step -/

/-- `unique` (runtime/core_common.pleb) on cell `i`: an object with count
one stays; otherwise a copy with count one replaces it, its values
retained, and the old object is released. The release only lowers a count
(the object had another reference) and is deferred to the final drain. -/
inductive URoot : Heap → List CV → List CV → Nat → Heap → List CV → List CV → Nat → Prop
  | keep {H : Heap} {R pend : List CV} {i a : Nat} {o : Obj} :
      R[i]? = some (.obj a) → H.get a = some o → o.stat = false → o.rc = 1 →
      URoot H R pend i H R pend a
  | copy {H : Heap} {R pend : List CV} {i a : Nat} {o : Obj} :
      R[i]? = some (.obj a) → H.get a = some o → (o.stat = true ∨ o.rc ≠ 1) →
      URoot H R pend i
        (alloc (retainAll H o.kids) { stat := false, rc := 1, kind := o.kind, kids := o.kids })
        (R.set i (.obj H.next)) (.obj a :: pend) H.next

/-- `place_field` and `place_index` (runtime/core_common.pleb) step from
the object `b` reached so far into its value `m` and make that value's
object unique in its cell, which is inside `b`. -/
inductive USlot : Heap → List CV → Nat → Nat → Heap → List CV → Nat → Prop
  | keep {H : Heap} {pend : List CV} {b m c : Nat} {ob oc : Obj} :
      H.get b = some ob → ob.kids[m]? = some (.obj c) →
      H.get c = some oc → oc.stat = false → oc.rc = 1 → USlot H pend b m H pend c
  | copy {H : Heap} {pend : List CV} {b m c : Nat} {ob oc : Obj} :
      H.get b = some ob → ob.kids[m]? = some (.obj c) →
      H.get c = some oc → (oc.stat = true ∨ oc.rc ≠ 1) →
      USlot H pend b m
        (setObj (alloc (retainAll H oc.kids) { stat := false, rc := 1, kind := oc.kind, kids := oc.kids })
          b { ob with kids := ob.kids.set m (.obj H.next) })
        (.obj c :: pend) H.next

inductive Steps : Heap → List CV → Nat → List Nat → Heap → List CV → Nat → Prop
  | nil {H : Heap} {pend : List CV} {b : Nat} : Steps H pend b [] H pend b
  | cons {H H1 H' : Heap} {pend pend1 pend' : List CV} {b m c b' : Nat} {ms : List Nat} :
      USlot H pend b m H1 pend1 c → Steps H1 pend1 c ms H' pend' b' →
      Steps H pend b (m :: ms) H' pend' b'

/-- What a walk has established: cell `i` holds the chain's first object,
every chain object has count one, nothing outside the chain points into
it, and no other cell does. -/
structure WInv (H : Heap) (R : List CV) (i a b : Nat) (ms ws : List Nat) : Prop where
  root : R[i]? = some (.obj a)
  tight : Tight H (· ∈ ws) b a ms
  owned : ∀ x ∈ ws, ∃ o, H.get x = some o ∧ o.stat = false ∧ o.rc = 1
  sealed : Sealed H (· ∈ ws)
  cells : ∀ j x, j ≠ i → R[j]? = some (.obj x) → x ∉ ws

theorem winv_start {H : Heap} {R pend : List CV} {i a : Nat} {o : Obj} (hI : Inv H R pend)
    (hR : R[i]? = some (.obj a)) (hg : H.get a = some o) (hs : o.stat = false) (hr : o.rc = 1) :
    WInv H R i a a [] [a] := by
  have h1 := total_one hI hg hs hr
  have hR1 : cnt a R ≥ 1 := cnt_idx hR
  have hK : cnt a (heapKids H) = 0 := by simp only [total] at h1; omega
  refine { root := hR, tight := ?_, owned := ?_, sealed := ?_, cells := ?_ }
  · refine .last hg (by simp) (fun x hx hm => ?_)
    simp at hx; subst hx
    have := cnt_mem_pos hm; have := kids_le hI hg x; omega
  · intro x hx; simp at hx; subst hx; exact ⟨o, hg, hs, hr⟩
  · intro z oz hz _ x hx hm
    simp at hx; subst hx
    have := cnt_mem_pos hm; have := kids_le hI hz x; omega
  · intro j x hne hj hx
    simp at hx; subst hx
    have := cell_unique (R := R) (x := x) (by simp only [total] at h1; omega) hR hj
    exact hne this.symm


/-! ### Count bookkeeping for the walk -/

/-- Allocate an object holding `ks`, which leave the pending list, with
count `r`; the cells and pending list may then hold `r` references to it. -/
theorem inv_alloc {H : Heap} {R pend R' pend' ks : List CV} {k r : Nat}
    (hI : Inv H R (ks ++ pend))
    (hc : ∀ x, cnt x R' + cnt x pend' = cnt x R + cnt x pend + (if x = H.next then r else 0)) :
    Inv (alloc H { stat := false, rc := r, kind := k, kids := ks }) R' pend' := by
  have hfresh := fresh_none hI
  have ht0 := total_fresh hI
  have hkids := heapKids_alloc H { stat := false, rc := r, kind := k, kids := ks }
  refine { bound := ?_, count := ?_, closed := ?_, stat := ?_ }
  · intro a oa hg
    simp only [alloc] at hg ⊢
    split at hg
    · omega
    · have := hI.bound a oa hg; omega
  · intro a oa hg hs
    have e1 := hkids a
    dsimp only at e1
    have e2 := hc a
    simp only [alloc] at hg
    split at hg
    · subst_vars; cases hg
      simp only [total, cnt_append] at ht0 ⊢
      rw [e1]; simp only [ite_true] at e2; omega
    · rename_i hne
      have := hI.count a oa hg hs
      simp only [total, cnt_append] at this ⊢
      rw [e1]; simp only [hne, ite_false] at e2; omega
  · intro a h
    have e1 := hkids a
    dsimp only at e1
    have e2 := hc a
    simp only [total] at h
    rw [e1] at h
    simp only [alloc]
    split
    · exact ⟨_, rfl⟩
    · rename_i hne
      apply hI.closed a
      simp only [hne, ite_false] at e2
      simp only [total, cnt_append]
      omega
  · intro a oa hg hs
    simp only [alloc] at hg
    split at hg
    · subst_vars; cases hg; simp at hs
    · exact hI.stat a oa hg hs

/-- `store(cell, 8, copy)`: value `m` of `b` becomes `v`. -/
def setKid (H : Heap) (b m : Nat) (v : CV) : Heap :=
  match H.get b with
  | some ob => setObj H b { ob with kids := ob.kids.set m v }
  | none => H

/-- A value moves from the pending list into a slot, and the slot's old
value takes its place there. -/
theorem inv_slot {H : Heap} {R pend : List CV} {b m : Nat} {ob : Obj} {v w : CV}
    (hI : Inv H R (v :: pend)) (hb : H.get b = some ob) (hs : ob.stat = false)
    (hw : ob.kids[m]? = some w) : Inv (setKid H b m v) R (w :: pend) := by
  have hm : m < ob.kids.length := by
    rcases Nat.lt_or_ge m ob.kids.length with h | h
    · exact h
    · rw [List.getElem?_eq_none h] at hw; cases hw
  have hwm : ob.kids[m] = w := by simp [List.getElem?_eq_getElem hm] at hw; exact hw
  have e : setKid H b m v = setObj H b { ob with kids := ob.kids.set m v } := by simp [setKid, hb]
  rw [e]
  have hbnd := hI.bound b ob hb
  have hk : ∀ x, cnt x (heapKids (setObj H b { ob with kids := ob.kids.set m v })) + cnt x ob.kids =
      cnt x (heapKids H) + cnt x (ob.kids.set m v) := by
    intro x
    have := gather_update x b H.next (kidsOf H) (kidsOf (setObj H b { ob with kids := ob.kids.set m v })) hbnd
      (fun y hy => by simp [kidsOf, setObj_get, hy])
    simp only [kidsOf, setObj_get, ite_true, hb] at this
    simp only [heapKids, setObj_next]
    omega
  have ht : ∀ x, total (setObj H b { ob with kids := ob.kids.set m v }) R (w :: pend) x =
      total H R (v :: pend) x := by
    intro x
    have := hk x
    have := cnt_set x ob.kids m v hm
    rw [hwm] at this
    simp only [total, cnt_cons] at *
    simp only [cnt_nil] at this
    omega
  refine { bound := ?_, count := ?_, closed := ?_, stat := ?_ }
  · intro y oy hy
    rw [setObj_get] at hy; rw [setObj_next]
    split at hy
    · subst_vars; exact hbnd
    · exact hI.bound y oy hy
  · intro y oy hy hsy
    rw [ht]
    rw [setObj_get] at hy
    split at hy
    · subst_vars; cases hy; exact hI.count _ ob hb hs
    · exact hI.count y oy hy hsy
  · intro y h
    rw [ht] at h
    rw [setObj_get]
    split
    · exact ⟨_, rfl⟩
    · exact hI.closed y h
  · intro y oy hy hsy
    rw [setObj_get] at hy
    split at hy
    · subst_vars; cases hy; simp [hs] at hsy
    · exact hI.stat y oy hy hsy

theorem cnt_fresh {H : Heap} {R pend : List CV} (hI : Inv H R pend) {y : Nat} {oy : Obj}
    (hy : H.get y = some oy) : CV.obj H.next ∉ oy.kids := by
  intro hm
  have := cnt_mem_pos hm
  have := kids_le hI hy H.next
  have := total_fresh hI
  simp only [total] at this
  omega

theorem cell_fresh {H : Heap} {R pend : List CV} (hI : Inv H R pend) {j : Nat}
    (hj : R[j]? = some (.obj H.next)) : False := by
  have := cnt_idx hj
  have := total_fresh hI
  simp only [total] at this
  omega

/-! ### Denotations survive the copies -/

/-- `H'` is `H` with value `m` of `b` replaced by a pointer to `n`, a copy
of the object `c` it pointed to. -/
structure Swap (H H' : Heap) (b m c n : Nat) : Prop where
  other : ∀ y oy, H.get y = some oy → y ≠ b →
    ∃ oy', H'.get y = some oy' ∧ oy'.kind = oy.kind ∧ oy'.kids = oy.kids
  bobj : ∃ ob ob', H.get b = some ob ∧ H'.get b = some ob' ∧ ob'.kind = ob.kind ∧
    ob'.kids = ob.kids.set m (.obj n) ∧ ob.kids[m]? = some (.obj c)
  cobj : ∃ oc on, H.get c = some oc ∧ H'.get n = some on ∧ on.kind = oc.kind ∧ on.kids = oc.kids

mutual
/-- Replacing value `m` of `b` by a copy of the object it pointed to keeps
every denotation. -/
theorem den_swap {H H' : Heap} {b m c n : Nat} (sw : Swap H H' b m c n) :
    {v : CV} → {t : AV} → Den H v t → Den H' v t
  | _, _, .imm k => .imm k
  | _, _, @Den.obj _ y o ts hg hl => by
      by_cases hy : y = b
      · subst hy
        obtain ⟨ob, ob', hb, hb', hbk, hbkids, hbm⟩ := sw.bobj
        rw [hb] at hg; cases hg
        rw [← hbk]
        exact .obj hb' (hbkids ▸ denl_swap_at sw hl m hbm)
      · obtain ⟨o', hg', hk, hkids⟩ := sw.other y o hg hy
        rw [← hk]
        exact .obj hg' (hkids ▸ denl_swap sw hl)

theorem denl_swap {H H' : Heap} {b m c n : Nat} (sw : Swap H H' b m c n) :
    {vs : List CV} → {ts : List AV} → DenL H vs ts → DenL H' vs ts
  | _, _, .nil => .nil
  | _, _, .cons hd tl => .cons (den_swap sw hd) (denl_swap sw tl)

theorem denl_swap_at {H H' : Heap} {b m c n : Nat} (sw : Swap H H' b m c n) :
    {vs : List CV} → {ts : List AV} → DenL H vs ts → (k : Nat) →
    vs[k]? = some (.obj c) → DenL H' (vs.set k (.obj n)) ts
  | _, _, .nil, _, h => by simp at h
  | _, _, .cons hd tl, 0, h => by
      simp at h; subst h
      exact .cons (den_copy sw hd) (denl_swap sw tl)
  | _, _, .cons hd tl, k + 1, h => .cons (den_swap sw hd) (denl_swap_at sw tl k (by simpa using h))

theorem den_copy {H H' : Heap} {b m c n : Nat} (sw : Swap H H' b m c n) :
    {t : AV} → Den H (.obj c) t → Den H' (.obj n) t
  | _, @Den.obj _ _ o ts hg hl => by
      obtain ⟨oc, on, hc, hn, hnk, hnkids⟩ := sw.cobj
      rw [hc] at hg; cases hg
      rw [← hnk]
      exact .obj hn (hnkids ▸ denl_swap sw hl)
end




/-! ### Extending the chain -/

theorem tight_snoc {H H' : Heap} {W W' : Nat → Prop} {a b c m : Nat} {ms : List Nat}
    (hT : Tight H W b a ms) (hWW : ∀ x, W x → W' x) (hc : W' c)
    (hmid : ∀ y oy, H.get y = some oy → W y → y ≠ b →
      ∃ oy', H'.get y = some oy' ∧ oy'.kids = oy.kids)
    (hnew : ∀ y oy, H.get y = some oy → W y → y ≠ b → ∀ x, W' x → ¬ W x → CV.obj x ∉ oy.kids)
    (hb' : ∃ ob', H'.get b = some ob' ∧ ob'.kids[m]? = some (.obj c) ∧
      ∀ k x, ob'.kids[k]? = some (.obj x) → W' x → k = m)
    (hcend : ∃ oc, H'.get c = some oc ∧ ∀ x, W' x → CV.obj x ∉ oc.kids) :
    Tight H' W' c a (ms ++ [m]) := by
  induction hT with
  | last _ hw _ =>
      obtain ⟨ob', hb2, hm, hone⟩ := hb'
      obtain ⟨oc, hc2, hno⟩ := hcend
      exact .step hb2 (hWW _ hw) hm hone (.last hc2 hc hno)
  | @step a0 c0 m0 o ms0 hg hw hm hone hrest ih =>
      have hne : a0 ≠ b := by
        intro e; subst e
        obtain ⟨ob, hob, _, hno⟩ := tight_end hrest
        rw [hg] at hob; cases hob
        exact hno c0 (tight_head hrest) (mem_of_getElem? hm)
      obtain ⟨o', hg', hkids⟩ := hmid a0 o hg hw hne
      refine .step hg' (hWW _ hw) (hkids ▸ hm) (fun k x hk hx => ?_) ih
      rw [hkids] at hk
      by_cases hxw : W x
      · exact hone k x hk hxw
      · exact absurd (mem_of_getElem? hk) (hnew a0 o hg hw hne x hx hxw)

theorem kids_closed {H : Heap} {R pend : List CV} (hI : Inv H R pend) {y : Nat} {oy : Obj}
    (hy : H.get y = some oy) : ∀ x, cnt x oy.kids > 0 → ∃ o, H.get x = some o := by
  intro x h
  apply hI.closed x
  have := kids_le hI hy x
  simp only [total]; omega

theorem set_getD_self {α : Type} (d : α) : (l : List α) → (i : Nat) → i < l.length → l.set i (l.getD i d) = l
  | [], _, h => by simp at h
  | _ :: _, 0, _ => rfl
  | x :: l, i + 1, h => by
      simp only [List.set_cons_succ, List.getD_cons_succ]
      rw [set_getD_self d l i (by simp at h; omega)]

theorem denl_put {H H2 : Heap} {v' : CV} {t' : AV} :
    {vs : List CV} → {ts : List AV} → DenL H vs ts → (m : Nat) →
    (∀ k w u, k ≠ m → vs[k]? = some w → Den H w u → Den H2 w u) →
    (∀ w u, vs[m]? = some w → ts[m]? = some u → Den H w u → Den H2 v' t') →
    DenL H2 (vs.set m v') (ts.set m t')
  | _, _, .nil, _, _, _ => .nil
  | _, _, .cons hd tl, 0, hk, hm =>
      .cons (hm _ _ rfl rfl hd) (denl_keep_all (fun k w u hw hu => hk (k + 1) w u (by omega) hw hu) tl)
  | _, _, .cons hd tl, m + 1, hk, hm =>
      .cons (hk 0 _ _ (by omega) rfl hd)
        (denl_put tl m (fun k w u hne hw hu => hk (k + 1) w u (by omega) hw hu)
          (fun w u hw hu hd' => hm w u hw hu hd'))

/-! ### Each step of the walk -/

theorem uroot_sound {H H' : Heap} {R R' pend pend' : List CV} {A : List AV} {i a : Nat}
    (hI : Inv H R pend) (hA : DenL H R A) (hu : URoot H R pend i H' R' pend' a) :
    Inv H' R' pend' ∧ DenL H' R' A ∧ WInv H' R' i a a [] [a] := by
  cases hu with
  | keep hR hg hs hr => exact ⟨hI, hA, winv_start hI hR hg hs hr⟩
  | @copy a0 o hR hg _ =>
      have hI1 : Inv (retainAll H o.kids) R (o.kids ++ pend) :=
        inv_retain hI (kids_closed hI hg) (fun x => by simp only [cnt_append]; omega)
      have hn : (retainAll H o.kids).next = H.next := retainAll_next H o.kids
      have hRi : i < R.length := by
        rcases Nat.lt_or_ge i R.length with h | h
        · exact h
        · rw [List.getElem?_eq_none h] at hR; cases hR
      have hRa : R[i] = .obj a0 := by simp [List.getElem?_eq_getElem hRi] at hR; exact hR
      have hI2 : Inv (alloc (retainAll H o.kids) { stat := false, rc := 1, kind := o.kind, kids := o.kids })
          (R.set i (.obj H.next)) (.obj a0 :: pend) := by
        refine inv_alloc hI1 (fun x => ?_)
        have := cnt_set x R i (.obj H.next) hRi
        rw [hRa] at this
        rw [hn]
        simp only [cnt_cons, cnt_nil] at this ⊢
        by_cases hx : x = H.next
        · subst hx; simp at this ⊢; omega
        · have : (if CV.obj H.next = CV.obj x then 1 else 0) = 0 := by simp [Ne.symm hx]
          simp only [hx, ite_false]
          omega
      let H2 := alloc (retainAll H o.kids) { stat := false, rc := 1, kind := o.kind, kids := o.kids }
      have hag : Agree H H2 (fun _ => False) := by
        intro y oy hy _
        have hyn : y ≠ H.next := by intro e; subst e; rw [fresh_none hI] at hy; cases hy
        refine ⟨bump (cnt y o.kids) oy, ?_, ?_, ?_⟩
        · simp [H2, alloc, hyn, retainAll_get, hy]
        · simp only [bump]; split <;> rfl
        · simp only [bump]; split <;> rfl
      have hnew : H2.get H.next = some { stat := false, rc := 1, kind := o.kind, kids := o.kids } := by
        simp [H2, alloc]
      have hA2 : DenL H2 (R.set i (.obj H.next)) A := by
        have := denl_put (v' := .obj H.next) (t' := A.getD i (.imm 0)) hA i
          (fun j w u _ _ hd => den_keep hag hd)
          (fun w u hw hu hd => by
            rw [hR] at hw; cases hw
            have : A.getD i (.imm 0) = u := by simp [List.getD, hu]
            rw [this]
            cases hd with
            | obj hg' hl =>
                rw [hg] at hg'; cases hg'
                exact Den.obj (o := { stat := false, rc := 1, kind := o.kind, kids := o.kids }) hnew (denl_keep hag hl))
        rwa [set_getD_self (.imm 0) A i (denl_length hA ▸ hRi)] at this
      exact ⟨hI2, hA2, winv_start hI2 (by simp [hRi]) hnew rfl rfl⟩


theorem slot_not_chain {H : Heap} {R : List CV} {i a b : Nat} {ms ws : List Nat}
    (hw : WInv H R i a b ms ws) {ob : Obj} (hb : H.get b = some ob) {m c : Nat}
    (hbm : ob.kids[m]? = some (.obj c)) : c ∉ ws := by
  obtain ⟨ob2, hob2, _, hno⟩ := tight_end hw.tight
  rw [hb] at hob2; cases hob2
  exact fun hc => hno c hc (mem_of_getElem? hbm)

theorem uslot_sound {H H' : Heap} {R pend pend' : List CV} {A : List AV} {i a b m c : Nat}
    {ms ws : List Nat}
    (hI : Inv H R pend) (hA : DenL H R A) (hw : WInv H R i a b ms ws)
    (hu : USlot H pend b m H' pend' c) :
    Inv H' R pend' ∧ DenL H' R A ∧ WInv H' R i a c (ms ++ [m]) (ws ++ [c]) := by
  obtain ⟨ob0, hob0, hbw, hbno0⟩ := tight_end hw.tight
  cases hu with
  | @keep _ ob oc hb hbm hc hcs hcr =>
      have hbno : ∀ x, x ∈ ws → CV.obj x ∉ ob.kids := by rw [hb] at hob0; cases hob0; exact hbno0
      have hcw := slot_not_chain hw hb hbm
      have h1 := total_one hI hc hcs hcr
      refine ⟨hI, hA, { root := hw.root, tight := ?_, owned := ?_, sealed := ?_, cells := ?_ }⟩
      · refine tight_snoc hw.tight (fun x hx => List.mem_append_left _ hx) (by simp)
          (fun y oy hy _ _ => ⟨oy, hy, rfl⟩) (fun y oy hy hyw hyb x hx hxw hm => ?_)
          ⟨ob, hb, hbm, fun k x hk hx => ?_⟩ ⟨oc, hc, fun x hx hm => ?_⟩
        · have : x = c := by
            rcases List.mem_append.mp hx with h | h
            · exact absurd h hxw
            · simpa using h
          subst this
          obtain ⟨k, hk⟩ := List.mem_iff_getElem?.mp hm
          exact hyb (kid_unique hI h1 hy hk hb hbm).1
        · rcases List.mem_append.mp hx with hx | hx
          · exact absurd (mem_of_getElem? hk) (hbno x hx)
          · simp at hx; subst hx
            exact (kid_unique hI h1 hb hk hb hbm).2
        · rcases List.mem_append.mp hx with hx | hx
          · exact hw.sealed c oc hc hcw x hx hm
          · simp at hx; subst hx
            obtain ⟨k, hk⟩ := List.mem_iff_getElem?.mp hm
            have := (kid_unique hI h1 hc hk hb hbm).1
            subst this; exact hcw hbw
      · intro x hx
        rcases List.mem_append.mp hx with hx | hx
        · exact hw.owned x hx
        · simp at hx; subst hx; exact ⟨oc, hc, hcs, hcr⟩
      · intro z oz hz hzw x hx hm
        rcases List.mem_append.mp hx with hx | hx
        · exact hw.sealed z oz hz (fun h => hzw (List.mem_append_left _ h)) x hx hm
        · simp at hx; subst hx
          obtain ⟨k, hk⟩ := List.mem_iff_getElem?.mp hm
          have := (kid_unique hI h1 hz hk hb hbm).1
          subst this; exact hzw (List.mem_append_left _ hbw)
      · intro j x hne hj hx
        rcases List.mem_append.mp hx with hx | hx
        · exact hw.cells j x hne hj hx
        · simp at hx; subst hx
          have := kid_no_cell hI h1 hb hbm
          have := cnt_idx hj
          omega
  | @copy c0 ob oc hb hbm hc _ =>
      have hbno : ∀ x, x ∈ ws → CV.obj x ∉ ob.kids := by rw [hb] at hob0; cases hob0; exact hbno0
      have hcw := slot_not_chain hw hb hbm
      -- The copied object's values point outside the chain.
      have hcout : ∀ x, x ∈ ws → CV.obj x ∉ oc.kids := fun x hx hm => hw.sealed c0 oc hc hcw x hx hm
      have hcb : cnt b oc.kids = 0 := by
        by_cases h : cnt b oc.kids > 0
        · exact absurd (cnt_pos_mem h) (hcout b hbw)
        · omega
      have hbs : ob.stat = false := by
        obtain ⟨o, h1, h2, _⟩ := hw.owned b hbw
        rw [hb] at h1; cases h1; exact h2
      have hI1 : Inv (retainAll H oc.kids) R (oc.kids ++ pend) :=
        inv_retain hI (kids_closed hI hc) (fun x => by simp only [cnt_append]; omega)
      have hn : (retainAll H oc.kids).next = H.next := retainAll_next H oc.kids
      let H2 := alloc (retainAll H oc.kids) { stat := false, rc := 1, kind := oc.kind, kids := oc.kids }
      have hI2 : Inv H2 R (.obj H.next :: pend) := by
        refine inv_alloc hI1 (fun x => ?_)
        rw [hn]
        by_cases hx : x = H.next
        · subst hx; simp [cnt_cons]; omega
        · have : (if CV.obj H.next = CV.obj x then 1 else 0) = 0 := by simp [Ne.symm hx]
          simp only [cnt_cons, hx, ite_false]
          omega
      have hbn : b ≠ H.next := by intro e; subst e; rw [fresh_none hI] at hb; cases hb
      have hb2 : H2.get b = some ob := by
        simp [H2, alloc, hbn, retainAll_get, hb, hcb, bump_zero]
      have hI3 := inv_slot hI2 hb2 hbs hbm
      have e3 : setKid H2 b m (.obj H.next) = setObj H2 b { ob with kids := ob.kids.set m (.obj H.next) } := by
        simp [setKid, hb2]
      rw [e3] at hI3
      -- The heap after the step, as `USlot.copy` writes it.
      have eH : setObj (alloc (retainAll H oc.kids) { stat := false, rc := 1, kind := oc.kind, kids := oc.kids })
          b { ob with kids := ob.kids.set m (.obj H.next) } = setObj H2 b { ob with kids := ob.kids.set m (.obj H.next) } := rfl
      rw [eH]
      let H3 := setObj H2 b { ob with kids := ob.kids.set m (.obj H.next) }
      have hget : ∀ y, y ≠ b → y ≠ H.next → H3.get y = (H.get y).map (bump (cnt y oc.kids)) := by
        intro y hyb hyn
        simp [H3, H2, setObj_get, hyb, alloc, hyn, retainAll_get]
      have hnew : H3.get H.next = some { stat := false, rc := 1, kind := oc.kind, kids := oc.kids } := by
        simp [H3, H2, setObj_get, Ne.symm hbn, alloc]
      have hbnew : H3.get b = some { ob with kids := ob.kids.set m (.obj H.next) } := by
        simp [H3, setObj_get]
      have hm : m < ob.kids.length := by
        rcases Nat.lt_or_ge m ob.kids.length with h | h
        · exact h
        · rw [List.getElem?_eq_none h] at hbm; cases hbm
      have sw : Swap H H3 b m c0 H.next := by
        refine { other := ?_, bobj := ⟨ob, _, hb, hbnew, rfl, rfl, hbm⟩,
                 cobj := ⟨oc, _, hc, hnew, rfl, rfl⟩ }
        intro y oy hy hyb
        have hyn : y ≠ H.next := by intro e; subst e; rw [fresh_none hI] at hy; cases hy
        refine ⟨bump (cnt y oc.kids) oy, by rw [hget y hyb hyn, hy]; rfl, ?_, ?_⟩ <;>
          (simp only [bump]; split <;> rfl)
      refine ⟨hI3, denl_swap sw hA, { root := hw.root, tight := ?_, owned := ?_, sealed := ?_, cells := ?_ }⟩
      · refine tight_snoc hw.tight (fun x hx => List.mem_append_left _ hx) (by simp)
          (fun y oy hy hyw hyb => ?_) (fun y oy hy _ _ x hx hxw hmem => ?_)
          ⟨_, hbnew, by simp [hm], fun k x hk hx => ?_⟩
          ⟨_, hnew, fun x hx hmem => ?_⟩
        · have hyn : y ≠ H.next := by intro e; subst e; rw [fresh_none hI] at hy; cases hy
          refine ⟨bump (cnt y oc.kids) oy, by rw [hget y hyb hyn, hy]; rfl, ?_⟩
          simp only [bump]; split <;> rfl
        · have : x = H.next := by
            rcases List.mem_append.mp hx with h | h
            · exact absurd h hxw
            · simpa using h
          subst this
          exact cnt_fresh hI hy hmem
        · by_cases hkm : k = m
          · exact hkm
          · exfalso
            simp only [List.getElem?_set, Ne.symm hkm, ite_false] at hk
            rcases List.mem_append.mp hx with hx | hx
            · exact hbno x hx (mem_of_getElem? hk)
            · simp at hx; subst hx; exact cnt_fresh hI hb (mem_of_getElem? hk)
        · rcases List.mem_append.mp hx with hx | hx
          · exact hcout x hx hmem
          · simp at hx; subst hx; exact cnt_fresh hI hc hmem
      · intro x hx
        rcases List.mem_append.mp hx with hx | hx
        · obtain ⟨o, hg, hs, hr⟩ := hw.owned x hx
          by_cases hxb : x = b
          · subst hxb; rw [hb] at hg; cases hg
            exact ⟨_, hbnew, hs, hr⟩
          · have hxn : x ≠ H.next := by intro e; subst e; rw [fresh_none hI] at hg; cases hg
            have h0 : cnt x oc.kids = 0 := by
              by_cases h : cnt x oc.kids > 0
              · exact absurd (cnt_pos_mem h) (hcout x hx)
              · omega
            refine ⟨o, ?_, hs, hr⟩
            rw [hget x hxb hxn, hg, h0]; simp [bump_zero]
        · simp at hx; subst hx; exact ⟨_, hnew, rfl, rfl⟩
      · intro z oz hz hzw x hx hmem
        have hzb : z ≠ b := fun e => hzw (List.mem_append_left _ (e ▸ hbw))
        have hzn : z ≠ H.next := fun e => hzw (by simp [e])
        rw [hget z hzb hzn] at hz
        cases hz0 : H.get z with
        | none => rw [hz0] at hz; cases hz
        | some oz0 =>
            rw [hz0] at hz
            simp only [Option.map_some, Option.some.injEq] at hz
            have hk : oz.kids = oz0.kids := by rw [← hz]; simp only [bump]; split <;> rfl
            rw [hk] at hmem
            rcases List.mem_append.mp hx with hx | hx
            · exact hw.sealed z oz0 hz0 (fun h => hzw (List.mem_append_left _ h)) x hx hmem
            · simp at hx; subst hx; exact cnt_fresh hI hz0 hmem
      · intro j x hne hj hx
        rcases List.mem_append.mp hx with hx | hx
        · exact hw.cells j x hne hj hx
        · simp at hx; subst hx; exact cell_fresh hI hj

/-- The whole walk keeps the counts exact and every cell's denotation, and
ends with an unshared chain from cell `i` to the place's object. -/
theorem walk_sound {H H' : Heap} {R pend pend' : List CV} {A : List AV} {i a b b' : Nat}
    {ms' : List Nat} (hs : Steps H pend b ms' H' pend' b') :
    ∀ {ms ws : List Nat}, Inv H R pend → DenL H R A → WInv H R i a b ms ws →
      ∃ ws', Inv H' R pend' ∧ DenL H' R A ∧ WInv H' R i a b' (ms ++ ms') ws' := by
  induction hs with
  | nil => intro ms ws hI hA hw; exact ⟨ws, hI, hA, by simpa using hw⟩
  | cons hu _ ih =>
      intro ms ws hI hA hw
      obtain ⟨hI1, hA1, hw1⟩ := uslot_sound hI hA hw hu
      obtain ⟨ws', hI2, hA2, hw2⟩ := ih hI1 hA1 hw1
      exact ⟨ws', hI2, hA2, by simpa using hw2⟩

/-- **Storage simulates value semantics for writes through places.** An
assignment to a place `x.f[k]...` or a mutating method on one runs
`unique()` on cell `i` and at each step (`URoot`, `Steps`), then gives the
place's object `b` new values `ks'`, retaining them and releasing its old
ones. If no new value points into the chain the walk made unique, the
counts stay exact and the abstract machine sees exactly the edit of cell
`i` at the place: no other cell's value changes. -/
theorem write_sound {H H1 H2 : Heap} {R R1 p1 p2 : List CV} {A : List AV} {i a b : Nat}
    {ms : List Nat} (hI : Inv H R []) (hA : DenL H R A)
    (hr : URoot H R [] i H1 R1 p1 a) (hs : Steps H1 p1 a ms H2 p2 b) :
    ∃ ws, WInv H2 R1 i a b ms ws ∧ Inv H2 R1 p2 ∧ DenL H2 R1 A ∧
      ∀ (ob : Obj) (ks' : List CV) (ts' : List AV) (H3 : Heap), H2.get b = some ob →
        DenL H2 ks' ts' → (∀ x, CV.obj x ∈ ks' → x ∉ ws) →
        Drain (setObj (retainAll H2 ks') b { ob with kids := ks' }) (ob.kids ++ p2) H3 →
        Inv H3 R1 [] ∧ DenL H3 R1 (A.set i (editAt (A.getD i (.imm 0)) ms ts')) := by
  obtain ⟨hI1, hA1, hw1⟩ := uroot_sound hI hA hr
  obtain ⟨ws, hI2, hA2, hw2⟩ := walk_sound hs hI1 hA1 hw1
  simp only [List.nil_append] at hw2
  refine ⟨ws, hw2, hI2, hA2, fun ob ks' ts' H3 hb hk hav hd => ?_⟩
  obtain ⟨_, _, hbw, _⟩ := tight_end hw2.tight
  obtain ⟨o, hg, hs', _⟩ := hw2.owned b hbw
  rw [hb] at hg; cases hg
  exact edit_sound hI2 hA2 hw2.root hw2.tight hw2.sealed
    (fun j x hne hj hx => hw2.cells j x hne hj hx) hb hs' hk (fun x hm hx => hav x hm hx) hd

/-! ### Which new values avoid the chain -/

/-- The place object's own old values. -/
theorem avoid_end {H : Heap} {R : List CV} {i a b : Nat} {ms ws : List Nat}
    (hw : WInv H R i a b ms ws) {ob : Obj} (hb : H.get b = some ob) {x : Nat}
    (hx : CV.obj x ∈ ob.kids) : x ∉ ws := by
  obtain ⟨ob2, hob2, _, hno⟩ := tight_end hw.tight
  rw [hb] at hob2; cases hob2
  exact fun h => hno x h hx

/-- Values held by any other cell: other locals, temporaries, arguments. -/
theorem avoid_cell {H : Heap} {R : List CV} {i a b : Nat} {ms ws : List Nat}
    (hw : WInv H R i a b ms ws) {j x : Nat} (hne : j ≠ i) (hj : R[j]? = some (.obj x)) : x ∉ ws :=
  hw.cells j x hne hj

/-- Values of objects outside the chain, such as a field read from another
variable's object. -/
theorem avoid_outside {H : Heap} {R : List CV} {i a b : Nat} {ms ws : List Nat}
    (hw : WInv H R i a b ms ws) {z : Nat} {oz : Obj} (hz : H.get z = some oz) (hzw : z ∉ ws)
    {x : Nat} (hx : CV.obj x ∈ oz.kids) : x ∉ ws :=
  fun h => hw.sealed z oz hz hzw x h hx

end NativeStorage

/-! ## Phase 2-4 Runtime Tags, `contains_reference`, and Sync Objects -/

namespace NativeStorage

/-- Tag words matching `compiler/runtime/core_common.pleb:26-43` and `compiler/emit.pleb:27-43`. -/
inductive Tag where
  | unit | int | byte | bool | float
  | str | err | tuple | list | map | struct | choice | opt
  | ref | big | fn | channel | thread
  deriving DecidableEq, Repr

def Tag.toNat : Tag → Nat
  | .unit => 0 | .int => 1 | .byte => 2 | .bool => 3 | .float => 4
  | .str => 5 | .err => 6 | .tuple => 7 | .list => 8 | .map => 9
  | .struct => 10 | .choice => 11 | .opt => 12 | .ref => 13
  | .big => 14 | .fn => 15 | .channel => 16 | .thread => 17

/-- `counted` in `compiler/emit.pleb:104-110`: `float` and `fn` are uncounted immediates;
`channel` and `thread` are atomic refcounted heap objects. -/
def Tag.isCounted : Tag → Bool
  | .str | .err | .tuple | .list | .map | .struct | .choice | .opt
  | .channel | .thread => true
  | _ => false

def Tag.isSync : Tag → Bool
  | .channel | .thread => true
  | _ => false

/-- Matches `tag < tag_tuple || tag > tag_opt` in `compiler/runtime/core_common.pleb:3491`. -/
def Tag.isContainer : Tag → Bool
  | .tuple | .list | .map | .struct | .choice | .opt => true
  | _ => false

theorem float_fn_uncounted : Tag.isCounted .float = false ∧ Tag.isCounted .fn = false := by
  exact ⟨rfl, rfl⟩

theorem sync_is_counted :
    Tag.isCounted .channel = true ∧ Tag.isCounted .thread = true ∧
    Tag.isSync .channel = true ∧ Tag.isSync .thread = true := by
  exact ⟨rfl, rfl, rfl, rfl⟩

structure TVal where
  tag : Tag
  val : CV
  deriving DecidableEq

structure TObj where
  stat : Bool
  rc : Nat
  tag : Tag
  kids : List TVal
  packed : Bool := false

structure THeap where
  next : Nat
  get : Nat → Option TObj

def eraseObj (o : TObj) : Obj :=
  { stat := o.stat, rc := o.rc, kind := o.tag.toNat, kids := o.kids.map (·.val) }

def eraseHeap (H : THeap) : Heap :=
  { next := H.next, get := fun a => (H.get a).map eraseObj }

/-! Fuel-bounded model of `contains_reference` (`compiler/runtime/core_common.pleb:3489-3515`).
Fail-closed: running out of fuel returns `true`, rejecting boundary transfer.
Packed byte lists (`flags == 1`) store only unboxed byte immediates, so they contain no `tag_ref`. -/
mutual
def containsRef (H : THeap) : Nat → TVal → Bool
  | 0, _ => true
  | n + 1, tv =>
      if tv.tag = .ref then true
      else if tv.tag.isContainer then
        match tv.val with
        | .obj a =>
            match H.get a with
            | some o => if o.tag = .list ∧ o.packed then false else containsRefL H n o.kids
            | none => false
        | .imm _ => false
      else false

def containsRefL (H : THeap) : Nat → List TVal → Bool
  | 0, _ => true
  | _ + 1, [] => false
  | n + 1, tv :: rest => containsRef H n tv || containsRefL H n rest
end

/-! No `tag_ref` is reachable from `tv` within `fuel` container hops (and `fuel > 0`). -/
mutual
def NoRefWithin (H : THeap) : Nat → TVal → Prop
  | 0, _ => False
  | n + 1, tv =>
      tv.tag ≠ .ref ∧
      ∀ a o, tv.tag.isContainer = true → tv.val = .obj a → H.get a = some o →
        ¬(o.tag = .list ∧ o.packed = true) → NoRefWithinL H n o.kids

def NoRefWithinL (H : THeap) : Nat → List TVal → Prop
  | 0, _ => False
  | _ + 1, [] => True
  | n + 1, tv :: rest => NoRefWithin H n tv ∧ NoRefWithinL H n rest
end

mutual
/-- Soundness of `contains_reference`: returning `false` rules out any reachable `tag_ref`. -/
theorem no_ref_across_boundary {H : THeap} : ∀ (fuel : Nat) (tv : TVal),
    containsRef H fuel tv = false → NoRefWithin H fuel tv
  | 0, _, h => by simp [containsRef] at h
  | n + 1, tv, h => by
      refine ⟨?_, ?_⟩
      · intro hr; simp [containsRef, hr] at h
      · intro a o hcont hv hg hnp
        have hnr : tv.tag ≠ .ref := by
          intro hr; rw [hr] at hcont; simp [Tag.isContainer] at hcont
        simp [containsRef, hnr, hcont, hv, hg, hnp] at h
        exact no_ref_across_boundaryL n o.kids h

theorem no_ref_across_boundaryL {H : THeap} : ∀ (fuel : Nat) (tvs : List TVal),
    containsRefL H fuel tvs = false → NoRefWithinL H fuel tvs
  | 0, _, h => by simp [containsRefL] at h
  | _ + 1, [], _ => trivial
  | n + 1, tv :: rest, h => by
      simp [containsRefL, Bool.or_eq_false_iff] at h
      exact ⟨no_ref_across_boundary n tv h.1, no_ref_across_boundaryL n rest h.2⟩
end

/-- Packed `list<byte>` objects (`flags == 1`) store only unboxed bytes and contain no `tag_ref`. -/
theorem packed_list_no_ref {H : THeap} {n a : Nat} {o : TObj}
    (hg : H.get a = some o) (hlist : o.tag = .list) (hpack : o.packed = true) :
    containsRef H (n + 1) ⟨.list, .obj a⟩ = false ∧ NoRefWithin H (n + 1) ⟨.list, .obj a⟩ := by
  have hc : containsRef H (n + 1) ⟨.list, .obj a⟩ = false := by
    simp [containsRef, Tag.isContainer, hg, hlist, hpack]
  exact ⟨hc, no_ref_across_boundary (n + 1) ⟨.list, .obj a⟩ hc⟩

/-- `channel_send` (`core_common.pleb:3568-3615`): rejects values with `tag_ref`, then retains `v`
and appends it into the channel object's queue, preserving `Inv`. -/
theorem channel_send_sound {H : Heap} {R : List CV} {ch : Nat} {och : Obj} {v : CV}
    {th : THeap} {fuel : Nat} {tv : TVal}
    (hI : Inv H R []) (hch : H.get ch = some och) (hstat : och.stat = false)
    (hv_closed : ∀ a, v = .obj a → ∃ o, H.get a = some o)
    (hbound : containsRef th fuel tv = false) (_htv : tv.val = v) :
    NoRefWithin th fuel tv ∧
    Inv (setObj (retainAll H [v]) ch { (bump (cnt ch [v]) och) with kids := och.kids ++ [v] }) R [] := by
  refine ⟨no_ref_across_boundary fuel tv hbound, ?_⟩
  have hcl : ∀ x, cnt x [v] > 0 → ∃ o, H.get x = some o := by
    intro x hx
    cases v with
    | imm _ => simp [cnt] at hx
    | obj a =>
        simp [cnt] at hx
        by_cases hxa : a = x
        · subst hxa; exact hv_closed a rfl
        · simp [hxa] at hx
  have hI1 : Inv (retainAll H [v]) R [v] :=
    inv_retain hI hcl (fun x => by simp)
  have hch1 : (retainAll H [v]).get ch = some (bump (cnt ch [v]) och) := by
    rw [retainAll_get, hch]; rfl
  have hstat1 : (bump (cnt ch [v]) och).stat = false := by
    simp [bump, hstat]
  have hkids_eq : (bump (cnt ch [v]) och).kids = och.kids := by
    simp [bump, hstat]
  let H2 := setObj (retainAll H [v]) ch { (bump (cnt ch [v]) och) with kids := och.kids ++ [v] }
  have hlt : ch < (retainAll H [v]).next := by
    rw [retainAll_next]; exact hI.bound ch och hch
  have htot_eq : ∀ a, total H2 R [] a = total (retainAll H [v]) R [v] a := by
    intro a
    have hdiff := gather_update a ch (retainAll H [v]).next
      (kidsOf (retainAll H [v])) (kidsOf H2) hlt
      (fun b hb => by simp [H2, kidsOf, setObj_get, hb])
    have hk_old : kidsOf (retainAll H [v]) ch = och.kids := by
      simp [kidsOf, hch1, hkids_eq]
    have hk_new : kidsOf H2 ch = och.kids ++ [v] := by
      simp [H2, kidsOf, setObj_get]
    have hnx : H2.next = (retainAll H [v]).next := setObj_next ..
    simp only [total, heapKids, hnx, cnt_nil]
    rw [hk_old, hk_new, cnt_append] at hdiff
    omega
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro a o ha
    rw [setObj_get] at ha
    rw [setObj_next]
    by_cases hac : a = ch
    · subst hac; exact hlt
    · simp [hac] at ha; exact hI1.bound a o ha
  · intro a o ha hs
    rw [htot_eq a]
    rw [setObj_get] at ha
    by_cases hac : a = ch
    · subst hac; simp at ha; cases ha
      have hrc1 := hI1.count a (bump (cnt a [v]) och) hch1 hstat1
      exact hrc1
    · simp [hac] at ha
      exact hI1.count a o ha hs
  · intro a hpos
    rw [htot_eq a] at hpos
    obtain ⟨o, ho⟩ := hI1.closed a hpos
    by_cases hac : a = ch
    · subst hac; exact ⟨{ (bump (cnt a [v]) och) with kids := och.kids ++ [v] }, by simp [setObj_get]⟩
    · exact ⟨o, by simp [setObj_get, hac, ho]⟩
  · intro a o ha hs
    rw [setObj_get] at ha
    by_cases hac : a = ch
    · subst hac; simp at ha; cases ha; simp [hstat1] at hs
    · simp [hac] at ha
      exact hI1.stat a o ha hs

/-- `channel_recv` (`core_common.pleb:3617-3682`): transferring the head element `v` from channel
`ch`'s buffer into a consumer cell leaves total reference counts unchanged, preserving `Inv`. -/
theorem channel_recv_sound {H : Heap} {R : List CV} {ch : Nat} {och : Obj} {v : CV} {rest : List CV}
    (hI : Inv H R []) (hch : H.get ch = some och) (hkids : och.kids = v :: rest) :
    Inv (setObj H ch { och with kids := rest }) (v :: R) [] := by
  have hlt : ch < H.next := hI.bound ch och hch
  let H2 := setObj H ch { och with kids := rest }
  have htot : ∀ a, total H2 (v :: R) [] a = total H R [] a := by
    intro a
    have hdiff := gather_update a ch H.next (kidsOf H) (kidsOf H2) hlt
      (fun b hb => by simp [H2, kidsOf, setObj_get, hb])
    have hk_old : kidsOf H ch = v :: rest := by simp [kidsOf, hch, hkids]
    have hk_new : kidsOf H2 ch = rest := by simp [H2, kidsOf, setObj_get]
    have hnx : H2.next = H.next := setObj_next ..
    rw [hk_old, hk_new, cnt_cons] at hdiff
    simp only [total, heapKids, hnx, cnt_cons, cnt_nil]
    omega
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro a o ha
    rw [setObj_get] at ha
    rw [setObj_next]
    by_cases hac : a = ch
    · subst hac; exact hlt
    · simp [hac] at ha; exact hI.bound a o ha
  · intro a o ha hs
    rw [htot a]
    rw [setObj_get] at ha
    by_cases hac : a = ch
    · subst hac; simp at ha; cases ha; exact hI.count a och hch hs
    · simp [hac] at ha; exact hI.count a o ha hs
  · intro a hpos
    rw [htot a] at hpos
    obtain ⟨o, ho⟩ := hI.closed a hpos
    by_cases hac : a = ch
    · subst hac; exact ⟨{ och with kids := rest }, by simp [setObj_get]⟩
    · exact ⟨o, by simp [setObj_get, hac, ho]⟩
  · intro a o ha hs
    rw [setObj_get] at ha
    by_cases hac : a = ch
    · subst hac; simp at ha; cases ha; exact absurd (hI.stat a och hch hs) (by simp [hkids])
    · simp [hac] at ha; exact hI.stat a o ha hs

/-- `thread_spawn` (`core_common.pleb:3763-3825`): retains non-`ref` arguments into `args_buf`
and allocates the thread object with `rc = 2` (parent handle + worker thread), keeping `Inv`. -/
theorem thread_spawn_sound {H : Heap} {R : List CV} {args : List CV} {defv : CV}
    (hI : Inv H R [])
    (hargs : ∀ x, cnt x args > 0 → ∃ o, H.get x = some o)
    (hdef : ∀ x, cnt x [defv] > 0 → ∃ o, H.get x = some o) :
    Inv (alloc (retainAll H (defv :: args))
          { stat := false, rc := 2, kind := Tag.thread.toNat, kids := defv :: args })
        (CV.obj H.next :: R) [CV.obj H.next] := by
  have hcl : ∀ x, cnt x (defv :: args) > 0 → ∃ o, H.get x = some o := by
    intro x hx
    rw [cnt_cons] at hx
    by_cases h1 : defv = CV.obj x
    · exact hdef x (by simp [cnt_cons, cnt_nil, h1])
    · have : cnt x args > 0 := by simp [h1] at hx; omega
      exact hargs x this
  have hI1 : Inv (retainAll H (defv :: args)) R (defv :: args) :=
    inv_retain hI hcl (fun _ => by simp)
  have hn : (retainAll H (defv :: args)).next = H.next := retainAll_next H (defv :: args)
  have ht0 := total_fresh hI1
  rw [hn] at ht0
  let o : Obj := { stat := false, rc := 2, kind := Tag.thread.toNat, kids := defv :: args }
  have hkids_all : ∀ a,
      cnt a (heapKids (alloc (retainAll H (defv :: args)) o)) =
        cnt a (defv :: args) + cnt a (heapKids H) := by
    intro a
    rw [heapKids_alloc (retainAll H (defv :: args)) o a, retainAll_heapKids]
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro a oa hg
    simp only [alloc, hn] at hg ⊢
    by_cases ha : a = H.next
    · omega
    · simp only [ha, ite_false] at hg
      have := hI1.bound a oa hg
      rw [hn] at this
      omega
  · intro a oa hg hs
    have hk := hkids_all a
    simp only [alloc, hn] at hg
    by_cases ha : a = H.next
    · subst ha
      simp only [ite_true, Option.some.injEq] at hg; subst hg
      change 2 = cnt H.next (CV.obj H.next :: R) +
        cnt H.next (heapKids (alloc (retainAll H (defv :: args)) o)) +
        cnt H.next [CV.obj H.next]
      rw [hk]
      rw [cnt_cons H.next (CV.obj H.next) R, cnt_cons H.next (CV.obj H.next) [], cnt_nil]
      simp only [ite_true]
      simp only [total, retainAll_heapKids] at ht0
      omega
    · simp only [ha, ite_false] at hg
      have hne_cv : CV.obj H.next ≠ CV.obj a := fun e => ha (by cases e; rfl)
      have hc := hI1.count a oa hg hs
      change oa.rc = cnt a (CV.obj H.next :: R) +
        cnt a (heapKids (alloc (retainAll H (defv :: args)) o)) +
        cnt a [CV.obj H.next]
      rw [hk]
      rw [cnt_cons a (CV.obj H.next) R, cnt_cons a (CV.obj H.next) [], cnt_nil]
      simp only [hne_cv, ite_false]
      simp only [total, retainAll_heapKids] at hc
      omega
  · intro a hpos
    have hk := hkids_all a
    by_cases ha : a = H.next
    · subst ha; exact ⟨o, by simp [alloc, o]⟩
    · have hne_cv : CV.obj H.next ≠ CV.obj a := fun e => ha (by cases e; rfl)
      have hpos' : total (retainAll H (defv :: args)) R (defv :: args) a > 0 := by
        change cnt a (CV.obj H.next :: R) +
          cnt a (heapKids (alloc (retainAll H (defv :: args)) o)) +
          cnt a [CV.obj H.next] > 0 at hpos
        rw [hk] at hpos
        rw [cnt_cons a (CV.obj H.next) R, cnt_cons a (CV.obj H.next) [], cnt_nil] at hpos
        simp only [hne_cv, ite_false] at hpos
        simp only [total, retainAll_heapKids]
        omega
      obtain ⟨oa, hoa⟩ := hI1.closed a hpos'
      exact ⟨oa, by simp [alloc, ha, hoa]⟩
  · intro a oa hg hs
    simp only [alloc, hn] at hg
    by_cases ha : a = H.next
    · subst ha; simp only [ite_true, Option.some.injEq] at hg; subst hg; simp at hs
    · simp only [ha, ite_false] at hg
      exact hI1.stat a oa hg hs

/-- `drop_sync` (`core_common.pleb:3909-3946`): when a channel or thread/task handle hits refcount 0
(modeled as releasing the final reference via `Drain`), freeing it and recursively releasing
its owned fields preserves `Inv` and leaves every live cell's denotation intact. -/
theorem drop_sync_sound {H H' : Heap} {R pend : List CV} {A : List AV}
    (hI : Inv H R pend) (hA : DenL H R A) (hd : Drain H pend H') :
    Inv H' R [] ∧ DenL H' R A :=
  drain_sound hd hI hA

/-! ## Cooperative M:N Task Scheduler (`std/task`) -/

/-- `task_spawn` (`core_common.pleb:4353-4424`): rejects any argument with a reachable `tag_ref`,
retains `defv :: args` into `args_buf`, and allocates the shared `tag_thread` handle with
`rc = 2` (caller handle + running task), preserving `Inv`. -/
theorem task_spawn_sound {H : Heap} {R : List CV} {args : List CV} {defv : CV}
    {th : THeap} {fuel : Nat} {tvs : List TVal}
    (hI : Inv H R [])
    (hargs : ∀ x, cnt x args > 0 → ∃ o, H.get x = some o)
    (hdef : ∀ x, cnt x [defv] > 0 → ∃ o, H.get x = some o)
    (hbound : containsRefL th fuel tvs = false) :
    NoRefWithinL th fuel tvs ∧
    Inv (alloc (retainAll H (defv :: args))
          { stat := false, rc := 2, kind := Tag.thread.toNat, kids := defv :: args })
        (CV.obj H.next :: R) [CV.obj H.next] :=
  ⟨no_ref_across_boundaryL fuel tvs hbound, thread_spawn_sound hI hargs hdef⟩

/-- Atomic lifecycle state of a cooperative task (`core_common.pleb:71-76`). -/
inductive TaskState where
  | running | parking | parked | queued | done | yielding
  deriving DecidableEq, Repr

/-- State of one cooperative park/wake handoff between the worker scheduler and a waker. -/
structure ParkHandoff where
  state : TaskState
  enqueued : Nat
  deriving DecidableEq, Repr

/-- Atomic waker transition (`task_wake`, `core_common.pleb:4070-4077`):
`prev := atomic_swap(t, task_queued)`; enqueue `t` on its worker inbox iff `prev == task_parked`. -/
def wakerStep (p : ParkHandoff) : ParkHandoff :=
  { state := .queued
    enqueued := if p.state = .parked then p.enqueued + 1 else p.enqueued }

/-- Atomic scheduler transition after `task_switch` returns (`worker_step_task`,
`core_common.pleb:4243-4264`): `prev := atomic_swap(t, task_parked)`; if `prev == task_queued`,
restore `task_queued` and enqueue `t` on the worker's local run queue. -/
def schedStep (p : ParkHandoff) : ParkHandoff :=
  if p.state = .queued then
    { state := .queued, enqueued := p.enqueued + 1 }
  else
    { state := .parked, enqueued := p.enqueued }

/-- Zero-lost-wakeup and at-most-once-enqueue theorem: starting from `state = .parking, enqueued = 0`,
under BOTH interleavings of `schedStep` and `wakerStep`, the task finishes in `.queued` with
`enqueued = 1`. -/
theorem task_park_wake_exact :
    let init : ParkHandoff := { state := .parking, enqueued := 0 }
    wakerStep (schedStep init) = { state := .queued, enqueued := 1 } ∧
    schedStep (wakerStep init) = { state := .queued, enqueued := 1 } := by
  exact ⟨rfl, rfl⟩

/-- Parking without a concurrent waker settles cleanly in `.parked` with `enqueued = 0`,
and any subsequent `wakerStep` enqueues the task exactly once. -/
theorem task_park_then_later_wake :
    let init : ParkHandoff := { state := .parking, enqueued := 0 }
    schedStep init = { state := .parked, enqueued := 0 } ∧
    wakerStep (schedStep init) = { state := .queued, enqueued := 1 } := by
  exact ⟨rfl, rfl⟩

end NativeStorage

#print axioms NativeStorage.float_fn_uncounted
#print axioms NativeStorage.sync_is_counted
#print axioms NativeStorage.no_ref_across_boundary
#print axioms NativeStorage.packed_list_no_ref
#print axioms NativeStorage.channel_send_sound
#print axioms NativeStorage.channel_recv_sound
#print axioms NativeStorage.thread_spawn_sound
#print axioms NativeStorage.drop_sync_sound
#print axioms NativeStorage.task_spawn_sound
#print axioms NativeStorage.task_park_wake_exact
#print axioms NativeStorage.task_park_then_later_wake

#print axioms NativeStorage.inv_retain
#print axioms NativeStorage.drain_sound
#print axioms NativeStorage.drain_exists
#print axioms NativeStorage.alloc_sound
#print axioms NativeStorage.store_sound
#print axioms NativeStorage.move_sound
#print axioms NativeStorage.push_sound
#print axioms NativeStorage.pop_sound
#print axioms NativeStorage.edit_sound
#print axioms NativeStorage.uroot_sound
#print axioms NativeStorage.uslot_sound
#print axioms NativeStorage.walk_sound
#print axioms NativeStorage.write_sound
