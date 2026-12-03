---
name: osint-report
description: Summarise a sensai-osint case — entities by type with provenance, relationships, every step's outcome, pending decisions and held findings — as Markdown, a JSON graph, or a cloud-safe version with all person data withheld; plus workflow suggestions derived from the findings. Use when the user wants results, a write-up, analysis or next actions from an investigation.
---

# osint-report

```sh
<cli> report <case>                     # full report (local only; contains person data if the case has any)
<cli> report <case> --out report.md     # written with mode 0600
<cli> report <case> --for-cloud         # organisation and infrastructure only; purpose and person data withheld
<cli> graph <case>                      # JSON entities and edges for your own analysis
<cli> admin suggest <case>              # workflow suggestions (renewals, lookalike-domain reviews, exposed services)
```

## Handling

- Analyse only the `--for-cloud` output when the analysis involves a cloud model or leaves the Mac. Never paste person data from the full report or the graph into a prompt, issue, message or file outside the case store.
- Keep provenance when summarising: say which tool found what, at what depth and confidence, and separate what was observed from what you infer.
- Report pending decisions and held findings as open questions for the person, not as results.
