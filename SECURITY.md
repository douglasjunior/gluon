# Security policy

## Supported versions

Only the **latest release** of Gluon receives security fixes. Please update before reporting.

## Reporting a vulnerability

Please report vulnerabilities **privately** with GitHub Security Advisories: on the repository's **Security** tab choose
**Report a vulnerability**. Do not open a public issue for a security problem.

Include what is affected (the app, the launcher, the enabler, the build scripts or CI), steps to reproduce, and the
impact you
see. We will acknowledge the report, work on a fix, and credit you in the release notes if you wish.

## What to know about Gluon's security model

- Gluon.app is ad-hoc signed and not notarized ([ADR 0018](docs/adr/0018-ad-hoc-signed-not-notarized.md)); macOS asks
  you to approve it on first launch.
- To work, the app modifies `/Applications/Steam.app` (installs an enabler dylib and re-signs Steam ad hoc) after
  backing up what it changes. It is
  reversible with **Restore Steam**.
- Gluon never redistributes proprietary components (D3DMetal comes from the user's own Apple download).
  Before importing it, Gluon checks that every native binary in the toolkit (D3DMetal.framework, libd3dshared.dylib) is
  signed by Apple (`codesign --verify --strict -R="anchor apple"`) and refuses anything else.
- Run Windows games you trust: Wine is not a security sandbox.
