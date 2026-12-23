# 0076 — A daily workflow checks each new Steam build and proposes its anchor file

- Status: Proposed
- Date: 2026-12-22

## Context and Problem Statement

Gluon learns of a new macOS Steam client when it reaches a user's Mac and something stops working. Valve publishes the
client's packages over HTTPS, with a public manifest per channel naming each package and its SHA-256, and the beta
channel can carry a build before the stable one does. `anchor_probe` already says, from the files alone, which features
the enabler finds in a build.

## Considered Options

- Wait for reports from users.
- A scheduled workflow that installs Steam on a macOS runner, lets it update and reads what it installed.
- A scheduled workflow that downloads the packages the manifests name and probes them without running anything.

## Decision Outcome

Chosen option: "download the packages and probe them", because the three packages that hold `steamclient.dylib`,
`steamservice.dylib` and the UI scripts are enough for every locator and for the `webpatch` rules, about 112 MB, and
nothing of Valve's has to run.

1. `scripts/check-steam-client.sh` does the work and runs on a maintainer's Mac too;
   `.github/workflows/steam-client.yml` only schedules it, once a day.
2. The downloaded files are untrusted data: each package must match the size and SHA-256 of the manifest, both binaries
   must carry Valve's Developer ID signature, only named members are extracted, and none of it is executed or
   committed. The job that reads them has a read-only token. A second job, on its own runner and checkout, holds the
   write permissions and gets one file from it, the results: per build a number, the channels, the kind of report, the
   UUID and the probe's text. It takes them as untrusted input, rejects any other shape, strips the text to what cannot
   leave its code block, and composes the titles, bodies and anchor file from its own checkout.
3. The `webpatch` check is the enabler's own `features/webpatch_rules.c`, run by `anchor_probe`.
4. The workflow only proposes. It opens one pull request or one issue per build and never merges. The pull request
   replaces the anchor file, so the folder keeps the single reference of
   [0075](0075-try-the-newest-tested-steam-build-on-any-steam.md). The values the probe cannot verify and the run in
   Steam stay with a maintainer
   ([anchor-maintenance.md](../../.agents/skills/steam-enabler/references/anchor-maintenance.md#automatic-check)).
5. It uses `GITHUB_TOKEN` and no other secret. CI on its pull requests waits for a maintainer's approval, which a
   personal access token or a GitHub App would avoid at the cost of a credential to keep.

### Consequences

- Good: a new build is known within a day, on the beta channel before it reaches the stable one, with the features that
  need work already named.
- Bad: it depends on Valve's manifest URLs, format and package names; a change there fails the run until the script
  follows it.
- Bad: a build that passes is not a tested build.
- Neutral: the repository must allow GitHub Actions to create pull requests.

## More Information

Builds on [0035](0035-steam-build-data-and-repository-checks.md) and
[0065](0065-find-steamui-scripts-by-content.md). Which anchor file is the reference:
[0075](0075-try-the-newest-tested-steam-build-on-any-steam.md).
