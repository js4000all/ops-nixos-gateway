# Development guidelines

## Small tidying (Tidy First?)

- Inspect the code touched by each task for small, behavior-preserving improvements that make the intended change easier to understand or verify.
- Prefer guard clauses, explanatory names, consistent ordering, and removing genuine dead code. Avoid speculative abstractions or broad refactors.
- Tidy before or after a behavioral change when it pays off; do not require tidying for every task. Keep changes small and separate structural and behavioral commits, preferably separate PRs where practical.
- Preserve a tested baseline during hardware troubleshooting. Do not mix unrelated cleanup into a failure investigation. Record what was tested and what remains unverified.
- Never weaken disk safety checks, SSH restrictions, or secret handling for convenience. Do not execute destructive tests on real hardware without explicit operator approval.
- Keep README and status notes aligned with actual results; do not mark untested behavior as verified. Never include PSKs or private keys in Git, ISO build inputs, or logs.
