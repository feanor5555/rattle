-- SPDX-License-Identifier: Apache-2.0
import Darwin.StackGuard
import Darwin.FileSum

/-! Check the optimized Darwin file-sum example on each side of #997.
Pass the old and new images in that order. Read the code from the modeled
text window. Only the subtraction and two guard words execute here. -/

open A64 Darwin.Stream

def main (args : List String) : IO Unit := do
  let [old, current] := args | throw (IO.userError "expected two optimized file-sum images")
  for (name,count,size) in [(old,2,4464),(current,1,1248)] do
    let b ← IO.FS.readBinFile name
    let start := {init b with pc := BitVec.ofNat 64 (base+0xc000)}
    let some s := run count start | throw (IO.userError "subtraction")
    let candidate := s.regs 9
    unless candidate.toNat + size == s.sp.toNat && s.sp == start.sp do
      throw (IO.userError "unexpected candidate stack pointer")
    unless s.code s.pc.toNat == some 0xeb1c013f && s.code (s.pc+4).toNat == some 0x5400004a do
      throw (IO.userError "unexpected stack guard")
    for lim in [candidate-16,candidate,candidate+16] do
      let input := writeReg s 28 lim
      let some t := run 2 input | throw (IO.userError "guard")
      let expected := if lim.toNat + size ≤ s.sp.toNat then s.pc+12 else s.pc+8
      unless t.pc == expected && t.sp == start.sp do throw (IO.userError "branch")
    -- B.GT instead of B.GE must take the overflow path on exact fit.
    let strict := {writeReg s 28 candidate with
      code := fun pc => if pc == (s.pc+4).toNat then some 0x5400004c else s.code pc}
    let some u := run 2 strict | throw (IO.userError "strict control")
    unless u.pc == s.pc+8 do throw (IO.userError "strict comparison accepted equality")
    IO.println s!"PASS frame {size} below, equal, above and strict control"
