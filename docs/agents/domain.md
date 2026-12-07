# Domain docs: layout and consumer rules (GauchoCode standard)

Single-context layout (default for every repo unless a monorepo explicitly needs per-package glossaries):

- `GLOSSARY.md` at the repo root — the ubiquitous-language glossary, maintained by the `domain-modeling` skill.
- `docs/adr/` — architecture decision records; the `domain-modeling` skill's ADR format.
- `docs/architecture.md` — structural decisions that are not ADR-worthy.

Consumer rules for agent skills:

- Read the glossary and any ADRs in the area being touched **before** proposing names, seams, or refactors; use the glossary terms exactly.
- Update `GLOSSARY.md` inline when a grilling/triage session lands terminology decisions.
- Never re-litigate a recorded ADR; open a new ADR to supersede.
