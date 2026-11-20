/-
  Relational semantics for the pure TAM transition.
-/

import TAMVirtualMachine

namespace MT.Verification

open TAMInst

def Halted (s : VMState) : Prop :=
  s.tam.tsCounter = -1

/--
Finite successful TAM runs.  The input list is the sequence of integers still
available to `GETINT`; it is external to `VMState`.
-/
inductive Run : VMState → List Int → VMState → List Int → Prop
  | refl {s input} : Run s input s input
  | progressed {s s' input} :
      step s = .progressed s' →
      Run s' input s'' input' →
      Run s input s'' input'
  | input {s s' input rest} (k : Int → StepResult) {i} :
      step s = .needInput s' k →
      input = i :: rest →
      k i = .progressed s'' →
      Run s'' rest s''' rest' →
      Run s input s''' rest'
  | halted {s input} :
      step s = .halted s' →
      Run s input s' input

def TAMTerminates (s : VMState) (input : List Int) : Prop :=
  ∃ s' input', Run s input s' input' ∧ Halted s'

end MT.Verification
