- Start date: 2026-12-29
- RFC PR: (fill in after opening)
- Tracking issue: #91

# Summary

Let a proved Rattle program start another program and wait for it. The theorem about a compiled program speaks of one
process that runs one program, and the Linux model leaves `fork`, `vfork`, `execve`, `execveat`, `wait4` and `waitid`
out on purpose (`left_out` in `rattle/logic/linux/calls/src/Calls.antt`). This RFC proposes what a proved program may
claim about a process that it starts and what it cannot. In short: it may claim what it asked Linux to do (the program
file, arguments, environment, working directory, descriptors and stdio), that a child was created, and the exit status
that `wait4` reported for that child. It may claim nothing about what the child does.

# Motivation

Rattle can build programs that start other programs only with `--unproved`. `std::process::Command::status` exists in
`rattle/library/std/src/process/launch.rt`, over the `unproved` modules `process/spawn.rt` and `os/unproved.rt`, and a
proved build refuses it. A port of a real program that runs a command (a compiler driver, a test runner, a shell tool)
cannot be proved today.

The hole is not only missing rows in the syscall table. The refinement theorem in
`rattle/compiler/backend/refinement/linux/` relates one process that runs one program to the MIR program that was
checked. After `fork` there are two processes, and after `execve` one of them runs a different program that was not
checked and may do anything Linux allows. Without saying what the parent may still assume, adding the calls would
either prove too much (about the child) or prove nothing (an axiom that hides the child).

The issue asks for a note first, discussed before any proof is written. This is that note.

# Guide-level explanation

A program starts a command and looks at its exit status:

```rattle
use std::process::Command;

fn main() -> u8 {
    let status = Command::new("/bin/true").status().unwrap();
    if status.success() { 0 } else { 1 }
}
```

With the design here, a proved build of this program can claim:

- on `Ok(status)`: Linux created a child process of this one; in that child `execve` replaced the program with the file
  named `/bin/true`, with the arguments, environment, working directory and three standard streams that `Command`
  configured; no descriptor that the parent had open was still open in the child except those streams (the parent marks
  all others close-on-exec before `execve`); and `status` is what `wait4` returned for that child: it exited with code
  0, or a signal ended it. `success()` is then true only in the first case;
- on `Err(error)`: the call failed before a child was left behind, or the child failed to `execve` and was reaped
  first. `error` is the error that Linux gave, for example `NotFound` for a path that does not exist, or `InvalidInput`
  for an argument with a zero byte, which `Command::check` refuses before `fork`.

What it cannot claim:

- what the child does. It may write to files or descriptors that the parent handed it, send signals, read anything it
  can read, or run forever. A parent that calls `status()` without a timeout may wait forever; its contract is partial
  (`#[partial]`) and promises nothing about termination;
- that the child is the same program as some separately proved Rattle build. A proof of a program does not transfer to a
  copy of it started as a child unless a later RFC composes the two proofs;
- that the path still names the same file later, or that a name looked up in `PATH` resolves to any particular file
  before `execve` does. The claim is about what the kernel loaded at `execve`;
- anything about credentials, resource limits, namespaces, controlling terminals, or descriptors inherited from
  foreign code that the parent did not open;
- `vfork` or `execveat`. The first step models `fork`, `execve` and `wait4`; `vfork` shares the parent's address
  space, which the one-process memory model is not ready for, and `execveat` adds directory-descriptor lookup.

# Reference-level explanation

## What already exists in the model

The x86-64 Linux user model already describes the calls themselves:

- `x86-model/x86-user/antt/X86User/Linux/Fork.antt`: `clone`, `fork` and `vfork`, child creation, descriptor copying
  and the notices `forked` and `childVisible`;
- `X86User/Linux/Execve/Call.antt`, `Loaded.antt`, `Stack.antt`: reading the path, arguments and environment,
  loading the ELF file and auxiliary vector, the new stack, and the `execDone` notice with `ExitStatus.replaced`;
- `X86User/Linux/Wait.antt` and `X86User/Linux/Children.antt`: `wait4` and `waitid` requests, the `KnownChild` list,
  exit status words, and the `finished` notice;
- `X86User/Linux/Interface.antt`: `NextProgram` (path, file, interpreter, `auxv`, `args`, `env`, blocked signals,
  descriptors), `ExitStatus` (`exited`, `killed`, `replaced`), and the world actions.

What is missing is not the description of a call, but its place in the theorem. `left_out` lists
`[fork, vfork, execve, execveat]` under "The theorem is about one process that runs one program" and
`[wait4, waitid]` under "A program starts no child". The compiler's built-ins do not include them. The proof connects
the checked MIR program to one process's execution; there is no relation between a parent's execution and a child's.

## One parent, an abstracted child

The theorem is extended to a small process family:

- The parent is the process the theorem is about, with its threads, memory, descriptors and the Linux state the model
  already tracks.
- A child made by `fork` is a new entry in a process table, with a copy of the parent's address space and descriptors as
  `Fork.antt` already computes. After a successful `execve` in the child, the child's state is the `NextProgram` that
  `Execve/Call.antt` computes from the file and the tables the parent passed.
- Steps of a child are not related to any MIR program. Each child step is a world transition: the child may perform any
  action Linux permits, with the effects on shared kernel objects (pipes, open file descriptions and offsets, files,
  process table and exit statuses) that Linux defines. The parent cannot observe the child's memory or registers.
  This keeps the child's behavior an over-approximation, never an assumption that it does what the parent expects.
- `fork` returns the child's pid in the parent and 0 in the child's step; `execve` in a child replaces that child's
  image with the loaded program or returns an error to it; `wait4` and `waitid` observe a child's termination status
  from the process table, leave the child unreaped until collected, and report the same errors as Linux (`ECHILD`,
  `EINTR`, `EINVAL`, and the rest) as `Wait.antt` already states.

The parent's own memory is unaffected by what a child does after `fork`: in the model the child has copies of the
parent's mappings, not shared writable pages (the kernel's copy-on-write is invisible except through shared file
descriptors and memory that the program itself asked to be shared). Shared descriptors and files are the place where a
child's effects reach the parent, and the existing io/file contracts already talk about those.

## Contract of `Command::status`

In words, for `Command::status(&mut self) -> io::Result<ExitStatus>`:

- `Ok(status)`: a child of the caller exists (or existed and was collected by this call) that was created by `fork` from
  this process; in it `execve` succeeded on a file whose bytes are the image loaded (`NextProgram.file`), with
  `NextProgram.args` and `NextProgram.env` equal to the lists the builder produced from the program name, arguments,
  environment changes and clear flag; its standard streams are the configured ones (parent's, `/dev/null`, or the pipe
  the parent holds); `NextProgram.descriptors` is exactly the three streams (the implementation closes all others on
  `execve`). The `ExitStatus` is `exited y` or `killed s` with the word `wait4` returned in the status buffer. A
  stopped or continued event is not reported, because the call passes no `WUNTRACED` or `WCONTINUED`.
- `Err(error)`: either `Command::check` refused the builder (a zero byte in the program, argument, environment value or
  directory, or a missing program argument) before any system call, or `fork` failed and no child was made, or the
  child failed between `fork` and `execve` (described by the pipe the implementation uses), in which case the child
  was waited for and reaped. No child is left running by a failed `status`.
- Partial: if the child does not end, `status` waits and does not return.

`spawn` and `output` get contracts in the same style in a later step: `spawn` returns on `Ok` the same child facts and
the owned pipe ends, without waiting; `output` reads both pipes to end of file while the child runs, so its contract
must also describe the bytes read and must not promise termination. Starting with `status` keeps the first contract to
one call path.

## Changes in `std` and the model

1. `x86-model`: add oracle tests for `fork`, `execve`, `wait4` and `waitid` rows in the existing x86-user test pattern
   (and `x86-oracle.yml` where hardware is needed), including error paths, `ECHILD`, stopped/continued flags that the
   step chooses not to use, and a child that writes to an inherited pipe before exiting. `vfork` and `execveat` stay
   out of scope.
2. `rattle/logic/linux/calls/src/Calls.antt`: remove `fork`, `execve`, `wait4` (and only these at first) from
   `left_out`; add the call signatures and their contracts in `rattle/logic/linux/calls`, matching the argument and
   buffer shapes that `std` passes. `Sysno.fork`, `Sysno.execve`, `Sysno.wait4` already exist in `Sysno`; no new
   number is invented.
3. Refinement (`rattle/compiler/backend/refinement/linux/`): extend the executable theorem from one process to a
   process family with the child abstraction above, so that a proved program's calls to these three syscalls go through
   the model instead of `left_out`. The verdict names the new model rows among its assumptions, as
   `rattle/docs/THREAT_MODEL.md` asks of every foreign call.
4. `std::process`: move `spawn.rt` and `launch.rt` out of the `unproved` module list when `status` is proved, or add a
   proved twin beside the unproved one while the rest of the API stays unproved. Their contracts say the facts above and
   nothing more.
5. Tests: a small proved program that calls `Command::status` on a program that exits 0 and one that exits 7, checking
   the status; a program whose contract is false (for example claims `success()` is true for `/bin/false`) must be
   refused; a test that a child writing to a pipe is observed by the parent; `rattle/docs/THREAT_MODEL.md` and
   `rattle/docs/` updated with what a proved spawn covers.

# Soundness and the trusted base

Adding `fork`, `execve` and `wait4` to the model adds foreign code to the trusted base, as every syscall row does. The
change cannot make a false proof pass only if:

- the model's rows are conservative: every behavior that Linux allows the child after `fork` or `execve` is a permitted
  world transition, and the status values `wait4` may return are exactly those Linux may return for that child;
- the child is abstract: no step of the parent's execution assumes the child runs proved code, terminates, or keeps any
  promise. A contract that only mentions the parent's memory, its descriptors, and the `ExitStatus` value keeps its
  meaning under any child behavior;
- the refinement theorem relates the parent to the same MIR program it proved before, with the new syscall calls
  answered by the model, not by an axiom that says the call succeeded;
- the oracle tests compare the new rows with real Linux on the same inputs, and a planted wrong row (for example a
  status word with the wrong byte, or a child that keeps a descriptor that `execve` should close) turns a test red.

The new trusted parts are the `x86-model` rows and the child abstraction in the refinement proof. Both are model code
with proofs and tests; no change is made to the AnTT kernel or to the compiler's trusted checker.

# Drawbacks

- The process family makes the refinement theorem larger. It has to carry a process table, shared kernel objects and
  the child abstraction, which is more proof work than a syscall row usually is.
- `Command::status` remains partial and can block forever; a proved program that wants a bound needs timeouts, which
  this RFC does not provide.
- Keeping `vfork`, `execveat` and `waitid` out of the first step means some Rust code still cannot be proved. That is
  deliberate: the first contract should be one that can be finished and tested.

# Alternatives

| Design | Why not |
|---|---|
| Do nothing | `Command::status` stays unproved; programs that start others cannot be proved. |
| Add the syscalls with an axiom that the child is benign | Proves something false: a child can write any shared file or never end. |
| Keep one process, model only `posix_spawn` | Linux's `posix_spawn` is implemented with `fork`/`clone` and `execve`; the model would still need the child, just hidden behind another name. |
| Model the child as an externally specified program with a contract | Useful later for composition of two proved programs, but it cannot cover `Command::new("/bin/sh")`, which is the common case. |
| Prove only `execve` by replacing the current process (`ExitStatus.replaced`), no child | `execve` replaces the program and never returns, so a caller cannot read the exit status; `status` needs a child. |

# Prior art

- Rust `std::process::Command` is the API being ported. Its documentation already draws the line this RFC draws: the
  caller gets a child handle and an exit status, not a promise about what the child does. Its Unix implementation uses
  `fork` and `execvp`, and then `waitpid`; `spawn.rt` follows that shape, with close-on-exec set on all descriptors.
- Linux man pages (`fork(2)`, `execve(2)`, `wait4(2)`, `waitid(2)`) are the reference for the calls' error cases and
  the status word that `Wait.antt` already models.
- Worked kernel refinement proofs (for example seL4-style specifications) model the kernel's process operations but do
  not relate a verified user program to an arbitrary child executable; the question of what a parent may claim about a
  foreign child is the part this RFC has to settle, not borrow.

# Unresolved questions

To settle in discussion before the proof PRs:

1. Is the child abstraction through world transitions acceptable, or do maintainers want the first step to compose two
   Rattle programs only (child's MIR related to its executable) and leave arbitrary executables for later?
2. Should `Command::status`'s first contract require that all other threads of the parent are idle during spawn (the
   existing API takes `&mut self`, but other threads can still open descriptors)? Or should the model state the fork
   snapshot as atomic?
3. Is `wait4` enough for the first step, or should `waitid` be included since `Wait.antt` already has it?
4. Where should the new model rows' oracle tests live: the existing `x86-user` test lists, or a new process test
   folder? (No new workflow is needed if the existing `x86-oracle` pattern can carry them.)
5. Should `spawn` and `output` share the model work, or wait until `status` lands and the process family is shown to
   hold?

# Revisions

- 2026-12-29: first draft.
