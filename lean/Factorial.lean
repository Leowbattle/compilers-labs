/-
  A source-level verification example: a recursive factorial MT program.
-/

import Semantics

namespace MT.Verification

open MTType BinOperator UnOperator Command Declaration Program
open Expr (LitInteger LitBool BinOp UnOp Conditional FunctionCall)
open MT.Semantics

def factorialSpec : Nat → Nat
  | 0 => 1
  | n + 1 => (n + 1) * factorialSpec n

def factorialBody : Expr :=
  Conditional
    (BinOp LessEq (Expr.Identifier "n") (LitInteger 0))
    (LitInteger 1)
    (BinOp Multiplication (Expr.Identifier "n")
      (FunctionCall "fact" [BinOp Subtraction (Expr.Identifier "n") (LitInteger 1)]))

def factorialFunction : Function :=
  { name := "fact",
    params := [("n", TyInt)],
    ret := TyInt,
    body := factorialBody }

def factorialFuncs : FuncEnv :=
  [("fact", factorialFunction)]

def factorialDecl : Declaration :=
  FunctionDecl "fact" [("n", TyInt)] TyInt factorialBody

def factorialProgram (n : Nat) : Program :=
  LetIn [factorialDecl]
    (PrintInt (FunctionCall "fact" [LitInteger (Int.ofNat n)]))

theorem evalFactBody (n : Nat) : ∀ (vars : VarEnv) (funcs : FuncEnv),
    lookupVar vars "n" = some (.int (Int.ofNat n)) →
    List.lookup "fact" funcs = some factorialFunction →
    EvalExpr vars funcs factorialBody (.int (Int.ofNat (factorialSpec n))) := by
  induction n with
  | zero =>
      intro vars funcs hlookup hfact
      apply EvalExpr.condTrue
      · refine EvalExpr.binOp
          (vx := .int (Int.ofNat 0)) (vy := .int 0) (v := .bool true) ?_ ?_ ?_
        · exact EvalExpr.var hlookup
        · exact EvalExpr.litInt 0
        · simp [evalBinOp]
      · exact EvalExpr.litInt 1
  | succ k ih =>
      intro vars funcs hlookup hfact
      have hsub : (Int.ofNat (k + 1) - 1) = Int.ofNat k := by
        have h : 1 ≤ k + 1 := by omega
        calc
          Int.ofNat (k + 1) - 1 = Int.ofNat (k + 1) - (1 : Int) := rfl
          _ = Int.ofNat (k + 1) - ((1 : Nat) : Int) := by rfl
          _ = Int.ofNat (k + 1 - 1) := (Int.ofNat_sub h).symm
          _ = Int.ofNat k := by simp
      apply EvalExpr.condFalse
      · refine EvalExpr.binOp
          (vx := .int (Int.ofNat (k + 1))) (vy := .int 0) (v := .bool false) ?_ ?_ ?_
        · exact EvalExpr.var hlookup
        · exact EvalExpr.litInt 0
        · simp [evalBinOp]
      · refine EvalExpr.binOp
          (vx := .int (Int.ofNat (k + 1)))
          (vy := .int (Int.ofNat (factorialSpec k)))
          (v := .int (Int.ofNat ((k + 1) * factorialSpec k))) ?_ ?_ ?_
        · exact EvalExpr.var hlookup
        · refine EvalExpr.call (f := factorialFunction)
            (vals := [.int (Int.ofNat k)])
            (v := .int (Int.ofNat (factorialSpec k))) ?_ ?_ ?_ ?_
          · exact hfact
          · refine EvalExprs.cons
              (v := .int (Int.ofNat k)) (vs := []) ?_ ?_
            · refine EvalExpr.binOp
                (vx := .int (Int.ofNat (k + 1))) (vy := .int 1)
                (v := .int (Int.ofNat k)) ?_ ?_ ?_
              · exact EvalExpr.var hlookup
              · exact EvalExpr.litInt 1
              · simp [evalBinOp]
            · exact EvalExprs.nil
          · rfl
          · change EvalExpr (bindParams factorialFunction.params [Value.int (Int.ofNat k)] vars)
              funcs factorialBody (Value.int (Int.ofNat (factorialSpec k)))
            apply ih (bindParams factorialFunction.params [Value.int (Int.ofNat k)] vars) funcs
            · simp [bindParams, factorialFunction, lookupVar]
            · exact hfact
        · simp [evalBinOp]

def factorialFinalState (n : Nat) : State :=
  { initialState with
    funcs := factorialFuncs,
    output := [Int.ofNat (factorialSpec n)] }

theorem factorialProgram_eval (n : Nat) :
    EvalProgram (factorialProgram n) initialState (factorialFinalState n) := by
  apply EvalProgram.letIn (s1 := { initialState with funcs := factorialFuncs })
  · apply EvalDecls.funDecl
    · apply EvalDecls.nil
  · apply ExecCommand.printInt
    · apply EvalExpr.call (f := factorialFunction)
      · simp [factorialFuncs]
      · apply EvalExprs.cons
        · exact EvalExpr.litInt (Int.ofNat n)
        · exact EvalExprs.nil
      · rfl
      · change EvalExpr
          (bindParams factorialFunction.params [Value.int (Int.ofNat n)] initialState.vars)
          factorialFuncs factorialBody (Value.int (Int.ofNat (factorialSpec n)))
        apply evalFactBody n
          (bindParams factorialFunction.params [Value.int (Int.ofNat n)] initialState.vars)
          factorialFuncs
        · simp [bindParams, factorialFunction, lookupVar]
        · simp [factorialFuncs]
    · rfl

theorem factorialProgram_output (n : Nat) :
    (factorialFinalState n).output = [Int.ofNat (factorialSpec n)] := rfl

theorem factorialProgram_terminates (n : Nat) :
    Terminates (factorialProgram n) initialState :=
  ⟨factorialFinalState n, factorialProgram_eval n⟩

end MT.Verification
