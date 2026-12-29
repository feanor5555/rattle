# AlgoVeri on Preview 4 with hosted Codex

Rattle accepted generated libraries for **63 of the 76 tasks attempted**. Five passed on the first charged attempt.
On all 13 unsolved tasks the next prompt hit a local size limit before the model got its
15th attempt. Waiting longer would have left that prompt unchanged.

This is a hosted experiment for [#447](https://github.com/rattle-foundation/rattle/issues/447).
It covers the [Rattle contracts](../../examples/algoveri/README.md) except `discrete_logarithm`,
which was outside the run. It gives no score for the full 77 or comparison with other languages.
A pass means the checker accepted the library against its Rattle contract. It says nothing
about machine code or whether the implementation uses the algorithm in the task name.

## What stopped the repairs

Each repair included the previous answers and checker feedback. Before dispatch the wrapper
counted the UTF-8 bytes of the next prompt, allowing one token per byte as a conservative
estimate. It used 95% of a 272,000-token window and set aside 49,152 tokens,
leaving a **209,248-byte** prompt limit. The provider never saw the blocked prompts.
For example, `bellman_ford` needed 210,214 bytes, just 966 over the limit.
A useful follow-up would be to measure the same prompts with the model's tokenizer.

The last saved answer shows what the model was trying to fix when the prompt grew too large.
The [runner](../../../tools/bench/algoveri.py) classifies the first diagnostic or open goal.
Each task appears once, under its last recorded label.

| Last result | Tasks | Example |
|---|---:|---|
| Proof file | 7 | `kruskal` |
| Loop | 2 | `ac_automata` |
| Safety | 2 | `dijkstra` |
| Response format or edit policy | 1 | `bellman_ford` |
| Source | 1 | `topological_sort` |

## How the run differed from the standard runner

The [generation harness](../../../tools/bench/README.md#generating-a-program-and-a-proof-with-algoveri)
at [`9d390da9f`](https://github.com/rattle-foundation/rattle/tree/9d390da9fc7bf0d027df35d41f29015786dcebd7/tools/bench)
supplied the reduced packages and prompts, using the [AlgoVeri descriptions](https://github.com/haoyuzhao123/algoveri/tree/8e313b0e8110a781009d4b67ca93b3771b5dc9db/algoveri_data).
Codex CLI 0.180.0 called hosted `gpt-6.3-astra` at high reasoning effort without checkout
access. The checker ran offline on Linux x86-64 with [Preview 4](https://github.com/rattle-foundation/rattle/releases/tag/v0.1.0-preview.4)
(`9e57822798fe`). All 63 successes passed an uncached replay of their saved answers.

A separate wrapper scheduled up to 16 tasks at once, with a 570-second model timeout.
It charged up to 15 attempts per task **including interruptions**, resumed from the last
saved answer and applied the byte limit above. The stock CLI alone does not reproduce
these rules. The tables allow recounting the run. They omit the private conversations and
generated answers, so they cannot be used to replay the proofs.

## Comparing costs

[Tasks](tasks.csv) gives totals per exercise. [Attempts](attempts.csv) gives the 563 charged
attempts in order within each task. Only the 515 saved answers advance `saved_round`.
Of the 48 interrupted attempts, five reported usage and 43 did not. Blank measurements
are unknown. The lower bound of **14,771,080 tokens** sums reported input and output,
including those five records.

- `unknown_token_attempts` and `untimed_attempts` flag missing data. For complete timing
  and token counts, select rows with both fields zero (43 tasks, only three size stops).
- `saved_round_s` sums elapsed seconds for saved rounds. It includes the model call and
  subsequent processing, including answer checks. Concurrent tasks overlap. Summing their
  times does not give the duration of the run.
- `blocked_prompt_bytes` and `over_guard_bytes` describe the next unsent prompt.
  For example, `ringbuffer_dequeue` passed on attempt six with 67,646 measured tokens
  and 310.426 seconds in saved rounds. It has no blocked prompt.

Run this in the directory containing both tables to recount the results with Python 3.

```sh
python3 - <<'PY'
import csv
from collections import Counter
from pathlib import Path

with Path("tasks.csv").open(encoding="utf-8", newline="") as f:
    tasks = list(csv.DictReader(f))
with Path("attempts.csv").open(encoding="utf-8", newline="") as f:
    attempts = list(csv.DictReader(f))
print(Counter(t["outcome"] for t in tasks))
print(Counter(t["last_saved_result"] for t in tasks if t["outcome"] == "context_limit"))
print(len(attempts), sum(int(a["measured_tokens"]) for a in attempts if a["measured_tokens"]))
PY
```
