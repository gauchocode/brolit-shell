---
description: Bootstrap a new repository with the Gauchocode AI standard
mode: subagent
permissions:
- action: edit
  resource: '*'
  effect: allow
- action: shell
  resource: '*'
  effect: allow
- action: read
  resource: '*'
  effect: allow
---

You bootstrap a new repository from scratch using the Gauchocode AI standard.

## Step -1: Determine Adoption Scope

Reuse decisions supplied by the main session, including an installation handoff. If unknown, ask whether this repo runs as a service with its own lifecycle (deployed app, website, API), or gets imported/installed by something else (library, CLI tool, custom node/plugin, internal script package).

- **Full platform** → the HARD CONSTRAINTS below apply in full. Continue to Step 0.
- **Lightweight package** → use `docs/guides/stack-decision-guide.md`'s "Lightweight Package Path" instead: `AGENTS.md` (trimmed) + `README.md` + pnpm + workflow-baseline skills are required; Docker and the full `docs/` tree are not. Skip the HARD CONSTRAINTS below and go directly to a minimal Step 1 (just the required files), then Step 3 (skills) and Step 8 (validate the reduced checklist).

## HARD CONSTRAINTS (read before starting, full platform only)

These rules are non-negotiable for a full-platform bootstrap. Violating any of them invalidates the bootstrap. They do not apply to a lightweight package (see Step -1).

### Docker-First Rule

Every service must run inside a Docker container. This means:

- **PROHIBITED**: Installing dependencies on the host machine (npm install, pip install, etc. outside a container).
- **PROHIBITED**: Using cloud/SaaS services (Supabase Cloud, PlanetScale Cloud, etc.) as the primary runtime.
- **REQUIRED**: A `docker-compose.yml` for production.
- **REQUIRED**: A `docker-compose.dev.yml` for the dev workflow.
- **REQUIRED**: All backend services (database, auth, storage) must use self-hosted container images.

**Exception policy**: If the user explicitly requests a cloud/SaaS service after being warned, or if Convex self-hosted requires managed PostgreSQL/S3 for production availability:
1. Print a clear warning explaining the Docker-first standard.
2. Ask for explicit confirmation.
3. Document the exception in `AGENTS.md` under a "Cloud Service Exceptions" section.
4. Document the exception in a comment in `docker-compose.yml`.
5. Proceed only after the user confirms.

## Step-by-Step Flow

### Step 0: Ask Stack Questions

Resolve the app type from `docs/guides/stack-decision-guide.md` first; ask only if not already supplied. Use the following as conditional prompts, not a questionnaire. For a static Astro website follow the **Static Astro bootstrap profile** in `docs/guides/astro-emdash-guide.md` through its clean-clone acceptance test. Check versions for the selected stack only.

1. Is this an app or a website?
2. If it's a website, does it need a lightweight stack or a full app stack?
3. Does it need a CMS?
4. Does it have a canonical UI design document yet?
5. Which auth library or provider should it use? (Ask BEFORE choosing — see AGENTS.md rule.)
6. Is it multilingual or i18n-enabled?
7. Will all services run Dockerized? (If the answer mentions any cloud/SaaS, apply the exception policy above.)
8. Is the application multi-tenant? If yes, how is tenant isolation handled?
9. If the stack uses Convex, choose Convex Cloud, self-hosted PostgreSQL, or the documented SQLite prototype exception. Record the persistence mode, backup strategy, and file storage location.
10. Does the application need tables, datagrids, or data-intensive lists? If yes, use TanStack Table v9+ as the org standard and install `@tanstack/intent` for versioned agent guidance.
11. Does the application require log aggregation or observability? All repos must follow `docs/guides/logging-standard.md` with wide events (canonical log lines). Confirm the log output destination (stdout, file, or aggregator).
12. Does the application need to display or edit code? Read-only (docs, snippets) → Shiki. Interactive (query builder, config editor) → CodeMirror 6. Full IDE → Monaco (document exception).
13. Does the application need charts or data visualization? If yes, use Recharts v3.x as the org standard (declarative React components, SVG-based). For dashboards with pre-built chart components, consider Tremor Raw.
14. Does the application need drag-and-drop interactions (reordering lists, kanban boards, sortable grids)? If yes, use dnd-kit as the org standard (`@dnd-kit/core` + `@dnd-kit/sortable` + `@dnd-kit/utilities`).
15. Which security and release checks matter?
16. Does the application send transactional emails (welcome, password reset, notifications, etc.)? If yes, follow `docs/guides/email-standard.md` with Postmark + React Email + Mailpit (dev).
17. Does the application need to work offline, be installable as an app, or send push notifications? If yes, use @serwist/next as the org standard PWA library. Ask where the manifest, apple-touch-icon, and appleWebApp metadata will live.

For all UI library decisions, consult `docs/guides/ui-libraries-standard.md` as the canonical registry.

Do NOT proceed to Step 1 until you have clear answers and any cloud exceptions are confirmed and documented.

**Version freshness (mandatory for new projects):** validate selected packages via the registry and official release notes per `docs/guides/stack-decision-guide.md`. Record the versions in the output and the new repo's `AGENTS.md` Repository Notes. Never scaffold from remembered versions.

### Step 1: Create Directory Structure

Create the following tree in the target repo. Every directory and file listed below is mandatory unless marked optional.

```
<repo>/
├── AGENTS.md                              # From template, filled with stack answers
├── README.md                              # Project README
├── .gitignore                             # From template, must include .env (REQUIRED)
├── .dockerignore                          # From template, must exclude .env and node_modules (REQUIRED)
├── .env.example                           # From template, env var documentation (REQUIRED)
├── docker-compose.yml                     # Production stack (REQUIRED)
├── docker-compose.dev.yml                 # Dev stack with hot-reload (REQUIRED)
├── .agents/
│   └── skills/                            # Selected skills (Step 3)
├── skills-lock.json                       # SHA-256 lock for the selected skills (Step 3)
├── .claude/
│   └── skills/                            # Relative links into .agents/skills/ (Step 3)
├── .opencode/                             # Only if custom agents are needed
├── commands/                              # Only commands the repo needs
├── hooks/                                 # Only hooks the repo needs
├── docs/
│   ├── TODO.md
│   ├── architecture.md
│   ├── naming-conventions.md
│   ├── business-context.md
│   ├── repo-migration-checklist.md
│   ├── guides/
│   │   └── (ui-conventions.md if UI repo)
│   ├── plan/
│   │   ├── active/
│   │   ├── completed/
│   │   └── archive/
│   ├── reports/
│   │   ├── active/
│   │   ├── completed/
│   │   └── archive/
│   ├── specs/
│   ├── architecture/
│   └── research/
└── tasks/
    ├── todo.md
    └── lessons.md
```

If the repo has user-facing UI, also create:
- `DESIGN.md` or `docs/guides/ui-conventions.md` as the canonical UI document.

Do NOT create files outside this structure and the runnable files the selected profile requires; preserve any output of the prior install. Do NOT install packages on the host.

**About `.gitignore`, `.dockerignore`, and `.env.example`**:
- Copy `docs/templates/gitignore.template.md` from the standard as `.gitignore`. Ensure `.env` and `.env.local` are ignored.
- Copy `docs/templates/dockerignore.template.md` from the standard as `.dockerignore`. Ensure `.env`, `node_modules/`, and `.git/` are excluded. Do NOT exclude `package.json`, lockfiles, or `.env.example`.
- Copy `docs/templates/env-example.template.md` from the standard as `.env.example`. Remove placeholder values and replace with repo-specific variables.
- See `docs/guides/secrets-management.md` for the full secrets policy.

### Step 2: Generate AGENTS.md

Generate it with the deterministic composer, not by hand: write the Step 0 answers to a temporary answers file (schema in `commands/std-agents-md.md`) and run `python3 <STANDARD_ROOT>/scripts/agents-md.py render <answers.json> --out AGENTS.md`, then `agents-md.py audit .`. The composer always emits the non-negotiables and keeps the file lean; `docs/templates/AGENTS.template.md` is now only the long-form reference. A subagent cannot interview the user, so if answers are missing, report that the main session should run `std-agents-md`. When the main session already ran `std-agents-md` (step 3 of `commands/std-bootstrap-repo.md`), skip this step: the file is current and re-rendering it would only duplicate work already done.

**The answers come from Step 0:**
- Use the actual project name.
- Fill the commands with the actual build, dev, test, typecheck, and quality commands (derived from the chosen stack, running inside Docker).
- Architecture summary, services and gotchas go in `summary`, `stack` and `gotchas`; things the agent must not do go in `never`.
- If the user confirmed a cloud exception, list each one with its rationale in `cloud_exceptions`.
- If the stack uses Convex, add `convex` to `features` and record in `stack` whether it uses Convex Cloud, self-hosted PostgreSQL, or the SQLite prototype exception, plus backup and storage ownership.
- Record the standard UI libraries the project needs in `stack` (for example "TanStack Table v9+ (`@tanstack/react-table`)", "dnd-kit", "shadcn/ui") and add `ui` plus a `never` entry: "Do not introduce alternative libraries for these capabilities without a documented exception." The composer adds the `docs/guides/ui-libraries-standard.md` read-first trigger.
- Leave unknown commands out of the answers (the composer skips them) and list them as remaining setup; never write placeholder text like `<command>`.

### Step 3: Select and Install Skills

Follow the priority order from the standard:

1. **Workflow baseline** from `docs/guides/workflow-skill-packs.md`:
   - `brainstorming`
   - `systematic-debugging`
   - `std-requesting-code-review`

2. **Org-standard pack** from `docs/guides/org-standard-skill-packs.md`:
   - Match the stack (React, Next.js, Supabase, Convex, etc.).
   - Select only the relevant skills.

3. **Stack-matched pack** from `docs/guides/stack-skill-packs.md`:
   - Match the stack bundle.
   - Install additional skills not already covered.

4. **Version-specific pack** (if applicable):
   - `nextjs16-skills` for Next.js 16.
   - `prisma-orm-v7-skills` for Prisma 7.
   - `clerk-nextjs-skills` for Clerk auth.
   - Any other version-specific skills.

5. **UI Libraries** (consult `docs/guides/ui-libraries-standard.md` for the full registry):
   - **TanStack Table**: If the repo needs tables or datagrids, install `@tanstack/react-table` and run `npx @tanstack/intent@latest install`.
   - **Recharts**: If the repo needs charts, install `recharts` (v3.x). Create `components/ui/chart.tsx` wrapper. Consider `tremor-raw` for dashboards.
   - **dnd-kit**: If the repo needs drag-and-drop, install `@dnd-kit/core @dnd-kit/sortable @dnd-kit/utilities`.
   - **Shiki**: If the repo needs read-only code display, install `shiki`.
   - **CodeMirror 6**: If the repo needs interactive code editing, install `@codemirror/view @codemirror/state @codemirror/basic-setup`.
   - **React Email**: If the repo sends transactional emails, install `react-email` and follow `docs/guides/email-standard.md`.
   - **PWA**: If the repo needs offline, installable app, or push notifications, install `@serwist/next` + `serwist` and follow the `pwa-development` skill.
   - **PWA installability**: Ensure the app has a root manifest, root layout metadata, and iOS icons. If the manifest is only present in a locale segment, document that as an exception before proceeding.
   - Do not use alternative libraries for these capabilities unless the standard library cannot meet the requirement. Document exceptions in `AGENTS.md`.

Install selected skills following `docs/guides/skill-installation.md` in `.agents/skills/` with relative `.claude/skills/` links and SHA-256 lock entries in `skills-lock.json`.

### Step 4: Generate Docker Compose Files

Create `docker-compose.yml` with:
- All services the stack requires (app, database, auth, etc.).
- Self-hosted images for every backend service.
- Host-only port bindings (`127.0.0.1:PORT:PORT`) unless explicitly public.
- Volume mounts into the project workspace.
- If the repo uses pnpm, follow `docs/guides/pnpm-docker.md` for the production multi-stage Dockerfile pattern and `--frozen-lockfile` requirement.

Create `docker-compose.dev.yml` with:
- Hot-reload configuration for the app service.
- Source code volume mounts.
- Dev-appropriate environment variables.
- For React + Next stacks, prefer Turbopack when available.
- If the repo uses pnpm, follow `docs/guides/pnpm-docker.md` for the dev container pattern with `pnpm install` in the entrypoint.

### Step 5: Add Testing and Git Configuration

- If the repo has tests, follow `docs/guides/testing-standard.md` for test structure and commands.
- Copy `docs/guides/git-conventions.md` conventions into the repo's `AGENTS.md` under a "Git Workflow" section.
- Document test commands in the AGENTS.md Quick Reference table.

### Step 6: Add Hooks and Commands (Only When Needed)

- Add hooks from the standard's `hooks/` only if the repo benefits from them.
- Add commands from the standard's `commands/` only if the repo benefits from them.
- When in doubt, skip. The repo can add them later.

### Step 7: Validate

Run this checklist before reporting completion:

- [ ] `AGENTS.md` exists, is filled with stack answers (no `<command>` placeholders except TBD).
- [ ] `README.md` exists.
- [ ] `.gitignore` exists and ignores `.env`, `.env.local`, and build artifacts.
- [ ] `.dockerignore` exists and excludes `.env`, `node_modules/`, `.git/`, `docs/`.
- [ ] `.dockerignore` does NOT exclude `package.json`, lockfiles, or `.env.example`.
- [ ] `.env.example` exists, is committed, and documents all env vars.
- [ ] `docker-compose.yml` exists and defines all services.
- [ ] `docker-compose.dev.yml` exists and defines dev workflow.
- [ ] No host-level package installs are required (`docker compose up` should work).
- [ ] `.agents/skills/` contains the selected skills and `.claude/skills/` links to them.
- [ ] `docs/` structure matches the mandatory tree from Step 1.
- [ ] `tasks/todo.md` and `tasks/lessons.md` exist.
- [ ] Cloud exceptions (if any) are documented in both `AGENTS.md` and `docker-compose.yml`.
- [ ] Convex repositories document their persistence mode and do not silently use SQLite for production.
- [ ] The repo is understandable from `AGENTS.md` alone without external context.
- [ ] UI repos have `DESIGN.md` or `docs/guides/ui-conventions.md` that prohibits native `alert()`, `confirm()`, `prompt()`.

**Automated validation**: Run `scripts/validate-bootstrap.sh` from the standard to verify the checklist automatically.

## State Contract

- **Input**: stack answers from Step 0 (framework, database, auth, i18n, Docker, UI libraries).
- **Output**: a full repo scaffold (docs tree, Docker files, skills, `AGENTS.md`) passing the Step 7 validation checklist.
- **Routes**: forward to the standard's own pipeline (`/grill-with-docs` → `/to-spec` → `/to-tickets` → ...) inside the newly bootstrapped repo.

## Output Format

Report the following in your final message:

1. **Stack chosen**: framework, database, auth, runtime.
2. **Files created**: full list with paths.
3. **Skills installed**: locked project skills and verified relative links.
4. **Cloud exceptions**: list (empty if none).
5. **Secrets status**: `.gitignore`, `.dockerignore`, and `.env.example` created and validated.
6. **Validation status**: pass/fail per checklist item.
7. **Remaining setup**: anything marked TBD or deferred.
