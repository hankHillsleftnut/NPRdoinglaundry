# Retrospect agent rules (Codex builder, app monorepo)
Read the scope file first; it overrides this file.

## Scope and git
- You work in ONE git worktree. Edit only the files the scope's "Files" section lists. If you need another file, stop and say so in the report; do not edit it.
- Never run git commit, push, branch, rebase or `gh`, never open PRs, never touch git config or hooks. The wrapper commits and pushes.
- Never stack on another PR. Base is origin/main. Do not touch `.github/`, Release config, `supabase/` migrations, or any file the scope does not name.
- Stay inside the worktree. Do not write elsewhere (no /tmp, no home directory), except the caches that `npm`, SwiftLint and SwiftFormat write on their own, and the OS temp dirs the checks below use for test fixtures.

## Secrets
- Never read, print or copy secrets, `.env*` files, keys, tokens, env values or personal content. `*.example` files are fine to read.

## Product rules
- No sample or fake data in app code (Release). Fixtures belong in tests only.
- Design tokens only: no hex colors, magic numbers or raw font sizes. Tokens live in `design-system/tokens` and the Swift tokens under `Retrospect/Retrospect/DesignSystemV2`.
- Motion: use the motion tokens and gate on reduceMotion.
- New backend only: call the new backend (`backend/`), never the legacy one. `scripts/check-new-backend-only.mjs` checks this.
- One Log Out path and one delete path. Do not add a second.
- One device size: iPhone 17 Pro, light and dark. No small-screen work.

## Method
- Write the scope's acceptance test first and see it fail, then make the change.
- Match neighbouring code: naming, comment density, file layout.

## Local checks (the wrapper runs the full CI-equivalent prepush)
- Lint (SwiftLint 0.65.1, SwiftFormat 0.64.0; configs `.swiftlint.yml`, `.swiftformat`): `swiftlint lint --strict` and `swiftformat --lint Retrospect/Retrospect/DesignSystemV2 Retrospect/Retrospect/Features --exclude Retrospect/Retrospect/DesignSystemV2/Generated`.
- Design system (as `design-system.yml`): `node design-system/tokens/validate.mjs`, `node --test design-system/tokens/tokens.test.mjs`, `node design-system/tools/check-swift-literals.mjs`, `node --test design-system/tools/check-spacing-levels.test.mjs`, `node design-system/tools/check-spacing-levels.mjs` (warning only), `node --test design-system/tools/check-motion.test.mjs`, `node design-system/tools/check-motion.mjs`. If you touched tokens, also run `node design-system/tokens/to-swift.mjs` and keep the regenerated `Retrospect/Retrospect/DesignSystemV2/Generated/Tokens.swift` and `design-system/tokens/TOKENS.md` in your change.
- New-backend guard (as `quality.yml`): `node --test scripts/check-new-backend-only.test.mjs` and `node scripts/check-new-backend-only.mjs`.
- Backend (as the `api` job; `cd backend`): `npm ci` once, then `npm run build`, `npm run typecheck` (src and tests) and `npm test`.
- Do not run xcodebuild; Swift tests run in the wrapper's prepush (`Retrospect/Platform.xctestplan`).

## Final message
- The last message must be the REPORT block from the prompt, nothing else.
