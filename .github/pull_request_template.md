## What and why

<!-- What does this change, and why? Link the issue if there is one. -->

## Checklist

- [ ] ADR added or updated if this changes a decision (`docs/adr/`, see CONTRIBUTING.md)
- [ ] Tests added or updated, and they pass (`swift test` in `components/launcher` and `components/app`;
  `./scripts/smoke.sh` if the runtime changed)
- [ ] Docs updated (README for user-facing changes, `docs/` for technical ones; README.pt-BR.md kept in sync)
- [ ] No proprietary binaries committed (`git ls-files | grep -Ei 'd3dmetal|crossover'` is empty)
- [ ] New dependencies pinned (submodule or `sbom.cdx.json`) and listed in `docs/LICENSES.md`
- [ ] Commits follow Conventional Commits
