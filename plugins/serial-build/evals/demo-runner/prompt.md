---
name: demo-runner
runs: 1
max_turns: 14
model: claude-haiku-5-5
allowed_tools: [Read, Glob, Grep, Bash, Agent]
---

Use the serial-build:demo-runner agent to run every step of the demo brief in docs/plan.md, the way a
newcomer would, then give me its report.
