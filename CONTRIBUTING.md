# Contributing

Most useful contributions: real production failure modes that aren't already documented here, with a short writeup of what you observed and what fixed it.

## What makes a good gotcha PR

- **Symptom is searchable.** The first line should match what someone googling the failure would type. Bad: "RLS issue". Good: "INSERT returns success but no row appears".
- **Root cause is one paragraph, not a wall of text.** What was actually happening under the hood?
- **Fix is specific.** A concrete `ALTER TABLE` or env var change, not a link to docs.
- **Real example beats hypothetical.** If you hit this in production, say so. The reader will trust the doc more.

## What makes a good pattern PR

- **Anchored to a real use case.** "When you'd reach for this" beats "this is a thing that exists".
- **SQL is copy-pasteable and runnable.** Use realistic table names, not `foo_bar`.
- **Common mistakes are listed.** What do people get wrong on first attempt?
- **Verification step is included.** How does someone confirm the policy actually does what it claims?

## Voice rule

No em dashes anywhere in this repo. Use ` - ` (hyphen with spaces) or restructure into separate sentences. The brand voice this repo is written in (Build Wright at BuildEngine) treats em dashes as an AI-writing tell. Contributors are asked to follow the same convention so the docs read consistently.

## Process

1. Fork the repo
2. Add or edit files in the relevant directory (`patterns/`, `gotchas/`, or `examples/`)
3. Update `README.md` table of contents if you added a new file
4. Open a PR with a one-paragraph description of what you're adding and why

If you're not sure whether something belongs, open an issue first and we'll talk.

## Acknowledgments

Patterns labeled "drawn from BuildEngine" came from real production code at [buildengine.tech](https://buildengine.tech). If your contribution comes from real production code, you can credit your project the same way.
