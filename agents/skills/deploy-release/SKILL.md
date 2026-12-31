---
name: deploy-release
description: Deploy a published version of the Gomoku website to a host, or go back to an older one, and verify the public address. Use only when Dominik asks for or agrees to this deployment. Not for making or publishing a release.
---

# Deploy release (role: Release manager)

> Source: `agents/skills/` in `dominik-skorka/gomoku-deploy`. `.agents/skills/` holds a generated copy; change the source and rebuild (see the AGENTS.md header).

Rules: AGENTS.md sections 1 and 2 (a deployment needs Dominik's explicit consent), "Releases" of the Project part. Runbook: `docs/DEPLOYMENT.md`.

## Preconditions (otherwise stop and report)

- Dominik agreed to this version on this host. Accepting a release PR is not consent to deploy it. The rehearsal host `runner` needs no consent: it changes nothing outside the CI machine.
- `vX.Y.Z` is a published release with `release.json`, `config.json` and `levels-v1.json` attached, and `ghcr.io/dominik-skorka/gomoku-edge:X.Y.Z` exists with the digest that the release text names.
- No other deployment to the host is running.

## Steps

1. Read which version the public address shows (`/config/release.json`). Tell Dominik in one line: from which version to which, and what a player notices (the changelog between them).
2. If this version was not deployed anywhere yet, run the workflow `Deploy` on `main` with host `runner` first, and with the version that runs now in `back_to`, if that one can be deployed.
3. Run the workflow `Deploy` on `main` with the host and the version. A real host waits for Dominik's approval on the page of the run: give him the link. Never approve it yourself, and never deploy to a real host from a session.
4. Read the log to the end. The last line has to be `ok    <address> runs vX.Y.Z`.
5. Open the page and check that "About" names the version and shows no component that differs.

## When it fails

Follow the table "When a deployment fails" in the runbook. Tell Dominik at once. The consent covers running the same version again. Going back to the version that ran before is another deployment: propose it with the reason, and wait for his consent. Never change a service on the host by hand, except to take an unsafe site offline when Dominik agrees.

## Output

- Report to Dominik in Polish: address, version before and now, link to the run, result of the checks, what to watch.

## Stop

One consent covers one version on one host. Creating keys, environments or a new host is not part of this skill.
