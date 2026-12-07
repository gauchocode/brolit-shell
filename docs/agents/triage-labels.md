# Triage labels: YouTrack mapping (GauchoCode standard)

Canonical role names come from the `triage` skill. Actual strings in this tracker:

## State roles → YouTrack tags

| Canonical role | YouTrack tag | Meaning |
|---|---|---|
| `needs-triage` | `needs-triage` | Maintainer needs to evaluate |
| `needs-info` | `needs-info` | Waiting on reporter for more information |
| `ready-for-agent` | `ready-for-agent` | Fully specified, ready for an AFK agent |
| `ready-for-human` | `ready-for-human` | Needs human implementation |
| `wontfix` | `wontfix` | Will not be actioned |

Exactly one state role per triaged issue, and exactly one category role. If state roles conflict, flag it and ask the maintainer before doing anything else.

Apply with `manage_issue_tags` (add the new one, remove the old one). Mutations require confirmation per the issue-tracker doc.

## Category roles → YouTrack Type field

| Canonical role | YouTrack Type | Meaning |
|---|---|---|
| `bug` | `Bug` | Something is broken |
| `enhancement` | `Feature` | New feature or improvement |

Apply with `update_issue` on the Type field when the project defines it; if the project has no Type field, use the tags `bug` / `enhancement` instead and record that choice here.

`wayfinder:*` tags are owned by `/wayfinder` and never combine with triage state roles on the same issue: wayfinder tickets are decisions, not implementation work.
