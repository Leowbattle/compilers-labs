/-
  Direct port of `TAMVirtualMachine.hs`, with a pure VM core.

  The machine transition is the pure `step` function.  The partial loop and the
  interactive input/output wrapper live outside the core.
-/

import Parser
import CodeGenerator

open TAMInst StackMode AddressOperation

structure TAMState where
  tsCode : List TAMInst
  tsCounter : Int
  tsStack : Stack
  tsSB : Int
  tsLB : Int
  deriving Inhabited, Repr

structure VMState where
  tam : TAMState
  output : List String
  deriving Inhabited, Repr

inductive TAMError
  | stackUnderflow
  | negativeAddress
  | addressOutOfBounds
  | labelNotFound (l : Label)
  | inputExhausted
  | invalidInput (s : String)
  | divisionByZero
  | invalidInstruction
  deriving BEq, Repr, Inhabited

instance : ToString TAMError where
  toString
    | .stackUnderflow => "stack underflow"
    | .negativeAddress => "negative stack address"
    | .addressOutOfBounds => "stack address out of bounds"
    | .labelNotFound l => s!"label not found: {l}"
    | .inputExhausted => "input exhausted"
    | .invalidInput s => s!"invalid input: {s}"
    | .divisionByZero => "division by zero"
    | .invalidInstruction => "invalid instruction"

/--
Result of one pure VM transition.

`needInput` suspends on `GETINT`; the caller supplies the next integer and
continues with `k`.  The prompt has already been appended to `output`.
-/
inductive StepResult where
  | progressed (s : VMState)
  | needInput (s : VMState) (k : Int → StepResult)
  | halted (s : VMState)
  | error (e : TAMError) (s : VMState)

structure VMResult where
  output : List String
  stack : Stack

def emit (s : VMState) (text : String) : VMState :=
  { s with output := s.output ++ [text] }

def tsPush (x : Int) (ts : TAMState) : TAMState :=
  { ts with tsStack := x :: ts.tsStack }

def tsPop (ts : TAMState) : Except TAMError (Int × TAMState) :=
  match ts.tsStack with
  | x :: xs => .ok (x, { ts with tsStack := xs })
  | [] => .error .stackUnderflow

def listGet {α : Type} (l : List α) (i : Int) : Except TAMError α :=
  if i < 0 then
    .error .negativeAddress
  else
    match l[i.toNat]? with
    | some x => .ok x
    | none => .error .addressOutOfBounds

def findLabelIdx : Nat → List TAMInst → Label → Option Nat
  | _, [], _ => none
  | i, x :: xs, l =>
      match x with
      | LABEL l' => if l == l' then some i else findLabelIdx (i + 1) xs l
      | _ => findLabelIdx (i + 1) xs l

def lookupLabel (prog : List TAMInst) (l : Label) : Except TAMError Int :=
  match findLabelIdx 0 prog l with
  | some i => .ok (Int.ofNat i)
  | none => .error (.labelNotFound l)

def boolAnd (x y : Int) : Int :=
  match (x, y) with
  | (_, 0) => 0
  | (0, _) => 0
  | (_, _) => 1

def boolOr (x y : Int) : Int :=
  match (x, y) with
  | (0, 0) => 0
  | (_, _) => 1

def boolNot (x : Int) : Int :=
  match x with
  | 0 => 1
  | _ => 0

/-- Pure state monad for instruction execution; no IO. -/
abbrev StepM (α : Type) := StateT VMState (Except TAMError) α

def pushT (x : Int) : StepM Unit := do
  let s ← get
  set { s with tam := tsPush x s.tam }

def popT : StepM Int := do
  let s ← get
  match tsPop s.tam with
  | .ok (x, tam') =>
      set { s with tam := tam' }
      return x
  | .error e => throw e

def continueT : StepM Unit := do
  let s ← get
  set { s with tam := { s.tam with tsCounter := s.tam.tsCounter + 1 } }

def setCounterT (c : Int) : StepM Unit := do
  let s ← get
  set { s with tam := { s.tam with tsCounter := c } }

def setLBT (lb : Int) : StepM Unit := do
  let s ← get
  set { s with tam := { s.tam with tsLB := lb } }

def varAddress (s : VMState) (mode : StackMode) (op : AddressOperation) (a : Int) : Int :=
  let base := if mode == StackBase then s.tam.tsSB else s.tam.tsLB
  let offset := if op == Plus then a else -a
  (Int.ofNat s.tam.tsStack.length) - (base + offset) - 1

def getVar (mode : StackMode) (op : AddressOperation) (a : Int) : StepM Int := do
  let s ← get
  listGet s.tam.tsStack (varAddress s mode op a)

def setVar (a x : Int) : StepM Unit := do
  if a < 0 then
    throw .negativeAddress
  let s ← get
  let (as, rest) := s.tam.tsStack.splitAt a.toNat
  match rest with
  | _ :: bs =>
      set { s with tam := { s.tam with tsStack := as ++ [x] ++ bs } }
  | [] => throw .addressOutOfBounds

def jumpToLabel (l : Label) : StepM Unit := do
  let s ← get
  match lookupLabel s.tam.tsCode l with
  | .ok i => setCounterT i
  | .error e => throw e

def popN : Nat → StepM (List Int)
  | 0 => return []
  | n + 1 => do
      let x ← popT
      let xs ← popN n
      return (x :: xs)

def dropN : Nat → StepM Unit
  | 0 => return ()
  | n + 1 => do
      let _ ← popT
      dropN n

/--
Execute a non-input instruction. `GETINT` is handled by `step` so that it can
suspend and request an integer from the caller.
-/
def executePure (inst : TAMInst) : StepM Unit :=
  match inst with
  | LOADL x => do
      pushT x
      continueT

  | ADD => do
      let x ← popT
      let y ← popT
      pushT (x + y)
      continueT

  | SUB => do
      let x ← popT
      let y ← popT
      pushT (y - x)
      continueT

  | MUL => do
      let x ← popT
      let y ← popT
      pushT (x * y)
      continueT

  | DIV => do
      let x ← popT
      let y ← popT
      if x == 0 then
        throw .divisionByZero
      else
        pushT (Int.fdiv y x)
        continueT

  | LSS => do
      let y ← popT
      let x ← popT
      pushT (if x < y then 1 else 0)
      continueT

  | GRT => do
      let y ← popT
      let x ← popT
      pushT (if x > y then 1 else 0)
      continueT

  | EQL => do
      let x ← popT
      let y ← popT
      pushT (if x == y then 1 else 0)
      continueT

  | AND => do
      let x ← popT
      let y ← popT
      pushT (boolAnd x y)
      continueT

  | OR => do
      let x ← popT
      let y ← popT
      pushT (boolOr x y)
      continueT

  | NOT => do
      let x ← popT
      pushT (boolNot x)
      continueT

  | NEG => do
      let x ← popT
      pushT (-x)
      continueT

  | HALT => setCounterT (-1)

  | GETINT =>
      -- Handled by `step`, which needs to suspend for input.
      throw .invalidInstruction

  | PUTINT => do
      let x ← popT
      let s ← get
      set (emit s s!"output > {x}\n")
      continueT

  | LABEL _ => continueT

  | JUMP l => jumpToLabel l

  | JUMPIFZ l => do
      let x ← popT
      if x == 0 then
        jumpToLabel l
      else
        continueT

  | LOAD mode op a => do
      let x ← getVar mode op a
      pushT x
      continueT

  | STORE mode op a => do
      let x ← popT
      let s ← get
      let addr := varAddress s mode op a
      setVar addr x
      continueT

  | CALL l => do
      let s ← get
      pushT s.tam.tsLB
      pushT (s.tam.tsCounter + 1)
      setLBT (Int.ofNat s.tam.tsStack.length)
      jumpToLabel l

  | RETURN n m => do
      let retVal ← popN n.toNat
      let ra ← popT
      let lb ← popT
      dropN m.toNat
      retVal.forM pushT
      setLBT lb
      setCounterT ra

def pushAndAdvance (s : VMState) (i : Int) : VMState :=
  { s with tam := { s.tam with
      tsStack := i :: s.tam.tsStack,
      tsCounter := s.tam.tsCounter + 1 } }

/-- The single pure TAM transition. -/
def step (s : VMState) : StepResult :=
  if s.tam.tsCounter == -1 then
    .halted s
  else
    match listGet s.tam.tsCode s.tam.tsCounter with
    | .error e => .error e s
    | .ok inst =>
        match inst with
        | GETINT =>
            let s' := emit s "Enter a number: \n"
            .needInput s' fun i => .progressed (pushAndAdvance s' i)
        | _ =>
            match StateT.run (executePure inst) s with
            | .ok (_, s') =>
                if s'.tam.tsCounter == -1 then .halted s' else .progressed s'
            | .error e => .error e s

def initialState (prog : List TAMInst) : TAMState :=
  { tsCode := prog, tsCounter := 0, tsStack := [], tsSB := 0, tsLB := 0 }

def initialVMState (prog : List TAMInst) : VMState :=
  { tam := initialState prog, output := [] }

/-- Pure execution with an explicit input sequence. -/
partial def runPureFrom (res : StepResult) (input : List Int) : Except TAMError VMResult :=
  match res with
  | .progressed s => runPureFrom (step s) input
  | .needInput _s k =>
      match input with
      | [] => .error .inputExhausted
      | i :: rest => runPureFrom (k i) rest
  | .halted s => .ok { output := s.output, stack := s.tam.tsStack }
  | .error e _ => .error e

def runPure (prog : List TAMInst) (input : List Int) : Except TAMError VMResult :=
  runPureFrom (step (initialVMState prog)) input

def showIntList (xs : List Int) : String :=
  "[" ++ String.intercalate "," (xs.map toString) ++ "]"

def printNewOutput (s : VMState) (printed : Nat) : IO Nat := do
  for line in s.output.drop printed do
    IO.print line
  return s.output.length

def parseInputLine (line : String) : Except TAMError Int :=
  match line.trimAscii.toString.toInt? with
  | some x => .ok x
  | none => .error (.invalidInput line)

def printTrace (s : VMState) : IO Unit := do
  match listGet s.tam.tsCode s.tam.tsCounter with
  | .ok inst =>
      IO.println (toString inst ++ "\t\t" ++ showIntList s.tam.tsStack)
  | .error _ => pure ()

mutual
  partial def runLoop (s : VMState) (printed : Nat) (trace : Bool) :
      IO (Except TAMError Stack) := do
    match step s with
    | .progressed s' =>
        let printed ← printNewOutput s' printed
        if trace then printTrace s'
        runLoop s' printed trace
    | .needInput s' k =>
        let printed ← printNewOutput s' printed
        let stdin ← IO.getStdin
        let line ← stdin.getLine
        match parseInputLine line with
        | .ok i => handleResult (k i) printed trace
        | .error e => return .error e
    | .halted s' =>
        let _ ← printNewOutput s' printed
        return .ok s'.tam.tsStack
    | .error e s' =>
        let _ ← printNewOutput s' printed
        return .error e

  partial def handleResult (res : StepResult) (printed : Nat) (trace : Bool) :
      IO (Except TAMError Stack) := do
    match res with
    | .progressed s =>
        let printed ← printNewOutput s printed
        if trace then printTrace s
        runLoop s printed trace
    | .needInput s k =>
        let printed ← printNewOutput s printed
        let stdin ← IO.getStdin
        let line ← stdin.getLine
        match parseInputLine line with
        | .ok i => handleResult (k i) printed trace
        | .error e => return .error e
    | .halted s =>
        let _ ← printNewOutput s printed
        return .ok s.tam.tsStack
    | .error e s =>
        let _ ← printNewOutput s printed
        return .error e
end

def runTAMIO (prog : List TAMInst) : IO (Except TAMError Stack) :=
  runLoop (initialVMState prog) 0 false

def traceTAMIO (prog : List TAMInst) : IO (Except TAMError Stack) :=
  runLoop (initialVMState prog) 0 true
