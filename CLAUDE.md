# Pocket

A macOS app: a movable, resizable floating widget with modules (Media,
Calendar, Notes, Mail, Chats, …). Sold as a lifetime license.

## Talking to the owner

- Answer in the language the owner writes in.
- Keep replies short and plain: a sentence or two. Go longer only when the
  owner asks for detail or it really matters (a crash, data loss, security).
  Offer a long write-up as a page instead of pasting it into the chat.
- Be extremely concise. Sacrifice grammar for the sake of concision.

## Code

- Code, comments, commit messages and branch names are in English, even when
  the conversation is not.

## Git

- Branches: `master` (stable, every push releases) ← `develop` ← work
  branches named `feat/<feature-or-idea>` or `debug/<problem>`.
- Claude may commit, push, open PRs into `develop` and merge them once CI is
  green. Pushing to `develop` needs no asking.
- Claude never merges into `master`. The furthest step is opening the PR
  `develop` → `master`; the owner merges it.
- No force push.
- A PR `develop` → `master` lists `Closes #N` for every issue it finishes.
- A PR `develop` → `master` that changes the app bumps `MARKETING_VERSION`
  in `project.yml` (own commit "Set the version to X.Y.Z", patch bump unless
  told otherwise). The Release workflow builds only for a version that has no
  release yet. When the PR doesn't change the app (docs, CLAUDE.md, CI
  only), ask the owner before bumping.

## CI

- CI and releases run on GitHub-hosted runners only (`ubuntu-latest` for lint
  and security, `macos-latest` for build and release). Never set up the
  owner's Mac as a self-hosted runner.
