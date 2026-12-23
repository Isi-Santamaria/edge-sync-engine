# Working in edge-sync-engine

This is a private project. Keep code, documentation and operational data
within the project. Do not publish packages, push to external services or
share repository content. Use synthetic telemetry and identities in examples.

## Start here

1. Read [Project context](PROJECT_CONTEXT.md) for decisions and their reasons.
2. Read [Current state](CURRENT_STATE.md) for working code, checks and next steps.
3. Check `git status --short --branch`, the [README](README.md) and relevant
   source files before changing anything. Preserve unrelated work.

Follow the maintainer's latest direction. Use the repository to establish
what exists. If guidance has drifted, correct the relevant document.
Treat examples, proposed endpoints and suggested limits as provisional.

## Working style

- Keep prototype changes small. Use the next numbered DbUp migration for
  every schema change, reference or seed data change, backfill and correction.
  Never edit or rename applied migrations or patch a database by hand.
- For design discussions, keep prose short. Use Mermaid sequence diagrams
  to show who commits what, how a failure occurs and where a retry resumes.
- For implementation, work in small end-to-end steps. Keep domain decisions
  such as asset visibility separate from transport and retry logic.
- Explain the trade-off behind a recommendation. Support capacity claims
  with measured workloads, including batch sizes and replica counts.
- Keep experiments in `samples/`. Avoid importing conventions or dependencies
  from unrelated projects just because they were used as references.

## Verification and handoff

- Do not add tests, test projects, test scripts or runners to this repository.
  Use relevant builds and manual verification. For persistence changes,
  inspect transaction boundaries and replay behaviour. For permission
  changes, check access grants and removal of cached data.
- Check Markdown links, diagrams and whitespace when editing documentation.
  Report checks run and any material gaps accurately.
- After meaningful work, refresh [Current state](CURRENT_STATE.md) in place.
  Keep it short and leave history to Git. Update [Project context](PROJECT_CONTEXT.md)
  when a lasting decision changes. Update this file only for working practices.
