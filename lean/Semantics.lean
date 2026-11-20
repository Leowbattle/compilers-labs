/-
  Source-level semantics for the MT AST.

  This is intentionally independent of the parser and the TAM compiler.  It is
  the specification used for MT program proofs.
-/

import MTParser

namespace MT.Semantics

open MTType BinOperator UnOperator Command Declaration Program
open Expr (LitInteger LitBool BinOp UnOp Conditional FunctionCall)

/-- Source-language values. Booleans are kept separate from integers. -/
inductive Value
  | int  (n : Int)
  | bool (b : Bool)
  deriving BEq, Repr, Inhabited

abbrev VarEnv := List (String × Value)

structure Function where
  name   : String
  params : List (String × MTType)
  ret    : MTType
  body   : Expr
  deriving Repr, Inhabited

abbrev FuncEnv := List (String × Function)

structure State where
  vars   : VarEnv
  funcs  : FuncEnv
  input  : List Int
  output : List Int
  deriving Repr, Inhabited

def bindParams (params : List (String × MTType)) (vals : List Value)
    (vars : VarEnv) : VarEnv :=
  (params.zip vals).map (fun ((name, _), v) => (name, v)) ++ vars

def updateVar (vars : VarEnv) (id : String) (v : Value) : VarEnv :=
  match vars with
  | [] => [(id, v)]
  | (k, x) :: xs => if k = id then (k, v) :: xs else (k, x) :: updateVar xs id v

def lookupVar (vars : VarEnv) (id : String) : Option Value :=
  List.lookup id vars

def evalBinOp : BinOperator → Value → Value → Option Value
  | .Addition, .int x, .int y => some (.int (x + y))
  | .Subtraction, .int x, .int y => some (.int (x - y))
  | .Multiplication, .int x, .int y => some (.int (x * y))
  | .Division, .int x, .int y =>
      if y = 0 then none else some (.int (Int.fdiv x y))
  | .BinAnd, .bool x, .bool y => some (.bool (x && y))
  | .BinOr, .bool x, .bool y => some (.bool (x || y))
  | .Less, .int x, .int y => some (.bool (x < y))
  | .LessEq, .int x, .int y => some (.bool (x ≤ y))
  | .Greater, .int x, .int y => some (.bool (x > y))
  | .GreaterEq, .int x, .int y => some (.bool (x ≥ y))
  | .Equals, .int x, .int y => some (.bool (x = y))
  | .Equals, .bool x, .bool y => some (.bool (x = y))
  | .NotEquals, .int x, .int y => some (.bool (x ≠ y))
  | .NotEquals, .bool x, .bool y => some (.bool (x ≠ y))
  | _, _, _ => none

def evalUnOp : UnOperator → Value → Option Value
  | .Negation, .int x => some (.int (-x))
  | .UnNot, .bool x => some (.bool (!x))
  | _, _ => none

mutual
  inductive EvalExpr : VarEnv → FuncEnv → Expr → Value → Prop
    | litInt {vars funcs} (n : Int) :
        EvalExpr vars funcs (LitInteger n) (.int n)
    | litBool {vars funcs} (b : Bool) :
        EvalExpr vars funcs (LitBool b) (.bool b)
    | var {vars funcs id v} :
        lookupVar vars id = some v →
        EvalExpr vars funcs (Expr.Identifier id) v
    | binOp {vars funcs op x y vx vy v} :
        EvalExpr vars funcs x vx →
        EvalExpr vars funcs y vy →
        evalBinOp op vx vy = some v →
        EvalExpr vars funcs (BinOp op x y) v
    | unOp {vars funcs op x vx v} :
        EvalExpr vars funcs x vx →
        evalUnOp op vx = some v →
        EvalExpr vars funcs (UnOp op x) v
    | condTrue {vars funcs cond yes no v} :
        EvalExpr vars funcs cond (.bool true) →
        EvalExpr vars funcs yes v →
        EvalExpr vars funcs (Conditional cond yes no) v
    | condFalse {vars funcs cond yes no v} :
        EvalExpr vars funcs cond (.bool false) →
        EvalExpr vars funcs no v →
        EvalExpr vars funcs (Conditional cond yes no) v
    | call {vars funcs name f args vals v} :
        List.lookup name funcs = some f →
        EvalExprs vars funcs args vals →
        f.params.length = vals.length →
        EvalExpr (bindParams f.params vals vars) funcs f.body v →
        EvalExpr vars funcs (FunctionCall name args) v

  inductive EvalExprs : VarEnv → FuncEnv → List Expr → List Value → Prop
    | nil {vars funcs} :
        EvalExprs vars funcs [] []
    | cons {vars funcs e es v vs} :
        EvalExpr vars funcs e v →
        EvalExprs vars funcs es vs →
        EvalExprs vars funcs (e :: es) (v :: vs)
end


mutual
  inductive ExecCommand : State → Command → State → Prop
    | assign {s s' id e v} :
        EvalExpr s.vars s.funcs e v →
        s' = { s with vars := updateVar s.vars id v } →
        ExecCommand s (Assignment id e) s'
    | ifTrue {s s' cond yes no} :
        EvalExpr s.vars s.funcs cond (.bool true) →
        ExecCommand s yes s' →
        ExecCommand s (IfThenElse cond yes no) s'
    | ifFalse {s s' cond yes no} :
        EvalExpr s.vars s.funcs cond (.bool false) →
        ExecCommand s no s' →
        ExecCommand s (IfThenElse cond yes no) s'
    | whileFalse {s cond body} :
        EvalExpr s.vars s.funcs cond (.bool false) →
        ExecCommand s (While cond body) s
    | whileTrue {s s1 s2 cond body} :
        EvalExpr s.vars s.funcs cond (.bool true) →
        ExecCommand s body s1 →
        ExecCommand s1 (While cond body) s2 →
        ExecCommand s (While cond body) s2
    | getInt {s id i rest} :
        s.input = i :: rest →
        ExecCommand s (GetInt id)
          { s with input := rest, vars := updateVar s.vars id (.int i) }
    | printInt {s s' e n} :
        EvalExpr s.vars s.funcs e (.int n) →
        s' = { s with output := s.output ++ [n] } →
        ExecCommand s (PrintInt e) s'
    | beginEnd {s s' cmds} :
        ExecCommands s cmds s' →
        ExecCommand s (BeginEnd cmds) s'

  inductive ExecCommands : State → List Command → State → Prop
    | nil {s} :
        ExecCommands s [] s
    | cons {s s1 s2 c cs} :
        ExecCommand s c s1 →
        ExecCommands s1 cs s2 →
        ExecCommands s (c :: cs) s2
end

inductive EvalDecls : List Declaration → State → State → Prop
  | nil {s} :
      EvalDecls [] s s
  | varDecl {s s' id ty rest} :
      EvalDecls rest { s with vars := (id, .int 0) :: s.vars } s' →
      EvalDecls (VarDecl id ty :: rest) s s'
  | varInit {s s' id ty e v rest} :
      EvalExpr s.vars s.funcs e v →
      EvalDecls rest { s with vars := (id, v) :: s.vars } s' →
      EvalDecls (VarInit id ty e :: rest) s s'
  | funDecl {s s' id args ty e rest} :
      EvalDecls rest
        { s with funcs :=
            (id, { name := id, params := args, ret := ty, body := e }) :: s.funcs }
        s' →
      EvalDecls (FunctionDecl id args ty e :: rest) s s'

inductive EvalProgram : Program → State → State → Prop
  | letIn {s s1 s2 decls cmd} :
      EvalDecls decls s s1 →
      ExecCommand s1 cmd s2 →
      EvalProgram (LetIn decls cmd) s s2

def initialState : State :=
  { vars := [], funcs := [], input := [], output := [] }

def Terminates (p : Program) (s : State) : Prop :=
  ∃ s', EvalProgram p s s'

end MT.Semantics
