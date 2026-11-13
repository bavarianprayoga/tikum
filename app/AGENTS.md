# AGENTS.md

<!-- CODEGRAPH_START -->
## CodeGraph

In repositories indexed by CodeGraph (a `.codegraph/` directory exists at the repo root), reach for it BEFORE grep/find or reading files when you need to understand or locate code:

- **MCP tool** (when available): `codegraph_explore` answers most code questions in one call — the relevant symbols' verbatim source plus the call paths between them, including dynamic-dispatch hops grep can't follow. Name a file or symbol in the query to read its current line-numbered source. If it's listed but deferred, load it by name via tool search.
- **Shell** (always works): `codegraph explore "<symbol names or question>"` prints the same output.

If there is no `.codegraph/` directory, skip CodeGraph entirely — indexing is the user's decision.
<!-- CODEGRAPH_END -->

## Workflow
- Implement directly. No specs, plans, or design docs unless asked.
- Diagnose before fixing: find the failing stage from logs, code, or actual behavior. No speculative rewrites.
- Make the smallest change that solves the problem. Don't touch unrelated code, formatting, or naming.
- Don't create new files unless told to.
- After changes, list exactly what you changed.

## Exploration
- fff: finding files and text search. Use instead of built-in grep/glob/find.
- codegraph: symbol lookup, callers/callees, and `codegraph_impact` before editing any function that has callers. Use instead of grep for finding definitions.
- If `.codegraph/` doesn't exist, fall back to fff. Don't initialize it without asking.

## Tests
- Add tests only to existing test files. Never create new test files.
- Only write a test if it would fail when the code breaks in a way that matters. No tests for trivial getters, mocks of mocks, or restating the implementation.

## Code style
- No defensive programming. Trust documented API and database contracts: no type checks on fields the contract guarantees, no invented payload variants, no fallback chains without evidence they occur.
- Validate only at trust boundaries (incoming HTTP requests, webhooks, user input) and for required business rules.
- Never remove or weaken authentication, account/session isolation, or side-effect guards (idempotency, duplicate-send checks), even if they look redundant.
- Prefer clear control flow and cohesive functions over chains of tiny helpers.
- Follow existing patterns in the codebase over general best practice.
