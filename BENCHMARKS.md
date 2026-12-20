# Benchmarks

The numbers here were measured, and each one says where. A cell marked *not measured* is empty because the
model it needs was not available on the measuring Mac. We left it blank rather than guess.

Measuring Mac: Apple M6, 24 GB, macOS 27.3, Command Line Tools only (Swift 6.4.2), December 2026. Models
through Ollama 0.40.24 on the same Mac (20 December 2026).

## How to reproduce

```bash
make eval                                                 # System One on eval/commands.jsonl (Ollama)
make eval-jev                                             # Jev kinds, actions and screen steps (JEV_API_KEY)
swift run -c release RedOSEval --agent-models --model gemma4:e4b-it-qat    # JSON vs line agent, Ollama
swift run -c release RedOSEval --agent-models --openai-url URL --model M   # same, OpenAI-compatible
swift run -c release RedOSEval --agent-models --copilot "$(command -v copilot)" --model claude-haiku-5.5
swift run -c release RedOSEval --bench                    # the pipeline's own costs, no model needed
```

`--agent-models` runs both screen agents with the same model on the 24 moments in `eval/agent.jsonl`. It
reports how many first steps were right and the time until the first step could run. The JSON agent ("before")
has to wait for the model's whole reply. The line agent ("after") runs a step as soon as its line is complete.

In the app, every screen task now writes per-action lines to `~/Library/Application Support/RedOS/timing.log`.
They hold action ids and durations only, never the request or the screen text:

```text
agent turn 1 · observe 0.080 · first line 0.410 · 3 lines in 1.200
agent turn 1 step 1 ui.press · observe 0.080 · inference 0.410 · dispatch 0.035
agent turn 1 · app response 0.210 after ui.press
```

- **observe**: reading the window (Accessibility tree, plus the frame from the screen stream when needed).
- **inference**: from asking the model until this action's line was complete.
- **dispatch**: running the action.
- **app response**: waiting until the screen is still again before the next look.

`AgentTiming.durations(_:in:)` reads them back to compute percentiles.

## Streaming pipeline (measured, `--bench`, 3 runs)

| What | Result |
| --- | --- |
| Parsing one agent line (`press #12`, `fill #4 "…"`, `key cmd+t`, …) | 8.1–8.4 µs |
| Frame filter per 3024×1964 BGRA frame (32×20 thumbnail + diff) | p50 0.05 ms, p95 0.05–0.08 ms |
| Frames kept out of 120, one window-sized change every 4 frames | 30 (identical frames dropped) |

At 8 fps the frame filter takes well under 0.1% of one core, and the parser adds nothing measurable compared
with the model.

## Waiting for the app (by design, not a measurement)

| | Before | After |
| --- | --- | --- |
| Pause between one look at the screen and the next | fixed 600 ms | until the screen has been still for 150 ms (at least 250 ms after the action, at most 600 ms) |
| Screenshot per step | a new window capture each step | crop of the newest significant frame from the stream |

Without Screen Recording, or with "Let RedOS see the screen" off, the agent falls back to the old fixed
600 ms pause.

## System One (`make eval`, eval/commands.jsonl)

This branch does not change System One. The one exception is that the agent-only `key.press` action is
left out of the routable catalog. The numbers below are the last runs saved in `eval/runs/` on the same Mac
(12 October 2026, gemma4:e4b-it-qat through Ollama). They are the baseline to compare against.

| Run | Right | Decision p50 / p95 | Argument extraction p50 / p95 |
| --- | --- | --- | --- |
| 2026-10-12 10:15 (105 commands) | 96/105 (91.4%) | 0.264 / 0.314 s | 0.472 / 0.733 s |
| 2026-10-12 00:26 (105 commands) | 91/105 (86.7%) | 0.239 / 0.285 s | 0.433 / 0.678 s |
| 2026-12-20 15:02 (105 commands, Ollama 0.40.24) | 91/105 (86.7%) | 0.06 / 0.08 s | 0.14 / 0.29 s |

Same accuracy as the 00:26 run in October, about four times faster (newer Mac and Ollama). The December run
also reports what the app does with the fast path and the fixes around the model: **99/105 (94.3%)** right
with valid arguments, arguments right in 66/69 (95.7%), whole decision with arguments p50 0.20 s, p95 0.36 s.

With the minimum probability at 0.5, 7 of the 25 requests that should not run a single action would run
one; at 0.85 (what Priority: Accuracy uses) 4, and at 0.9 1. None of them is a dangerous action: those always
ask first.

## Screen agent (eval/agent.jsonl, 24 moments)

| Agent | Right first step | First step p50 / p95 |
| --- | --- | --- |
| JSON agent, gemma4:e4b-it-qat (before) | 7/24 (29.2%) | 0.51–0.64 / 0.61–0.74 s |
| Line agent, gemma4:e4b-it-qat (after) | 12/24 (50.0%) | 0.27–0.29 / 0.52–0.56 s |
| JSON agent, claude-haiku-5.5 via Copilot (before) | 12–13/24 (50.0–54.2%) | 1.22–1.59 / 2.48–2.89 s † |
| Line agent, claude-haiku-5.5 via Copilot (after) | 21/24 (87.5%) | 1.15–1.71 / 2.43–2.94 s † |

Three runs on 20 December 2026 (Ollama 0.40.24): the right first steps were the same in every run, the times
are the range across runs. With the same small local model, the line agent starts its first step about twice
as soon and gets 5 more of the 24 moments right. Half of the first steps are still wrong with this model:
hard screen tasks go better with a cloud assistant.

With Claude Haiku 5.5 (three runs through the Copilot CLI, 20 December 2026) the line agent gets 21 of 24
first steps right in every run, against 12–13 for the JSON agent. † The Copilot CLI hands back the whole reply
at once, so these times include its own turn and show no streaming gain: they are not the model's time to
first token, and the line agent's speed advantage only shows with providers that stream (Ollama, OpenAI,
Anthropic, Gemini).
| Jev steps (`make eval-jev`, before = after: Jev is unchanged) | *not measured: no Jev key on the measuring Mac* | |

The streaming gain is the time between the first complete line and the end of the reply: it grows with
slower models and with replies that write more steps per turn. Cloud assistants and Jev are not measured
here.

## RedOS and Freefall

There is no side-by-side measurement: Freefall was never run on these 24 moments. Freefall's own
BENCHMARKS.md (run of 15 December 2026) reports whole tasks on its 10 fixture tasks: 26/30 (87%) with
claude-haiku-5.5 or gpt-6-luna, median 3.4–3.8 s per task. Here, with the same claude-haiku-5.5, RedOS's line
agent gets 21/24 (87.5%) first steps right. The two numbers measure different things on different tasks (a
whole task there, the first step here), so they say the two agents are in the same range with the same model,
not that one is better. The line grammar and the "run a step as soon as its line is complete" idea come from
Freefall.
