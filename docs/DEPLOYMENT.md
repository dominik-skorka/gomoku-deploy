# Deployment

How a published version of the website gets to a host, and back.  What the
hosted form is: [ARCHITECTURE.md](ARCHITECTURE.md#the-hosted-form).  A laptop
needs none of this: `docker compose up -d`.

A release is not a deployment.  Each deployment, going back included, needs
Dominik's consent.  Running the same version again after a failure does not.

There is no public host yet.  `runner` is a rehearsal: containers on the machine
that runs the script, gone with it when that is a CI machine.

## Deploy a version

1. The version is [published](https://github.com/dominik-skorka/gomoku-deploy/releases)
   and has an image of the edge, so it is newer than 0.1.0.
2. Start the workflow [Deploy](https://github.com/dominik-skorka/gomoku-deploy/actions/workflows/deploy.yml)
   on `main` with the host and the version.  For a real host it waits for an
   approval on the page of the run.  On a machine with Docker the same is

   ```bash
   scripts/deploy.sh runner 0.2.0
   ```

3. The last line says `ok    https://… runs v0.2.0`.  "About" on the page
   shows the same version.

The script finds all three images before it changes anything.  Then it replaces
the server, the page and the edge, in this order, and waits up to five minutes
until the public address shows exactly the manifest of the version.  At the end
it checks what `scripts/check_site.sh` and `scripts/check_public.sh` check.
While it runs, players may get parts of both versions; a game goes on, because
its state is in the browser.

## Go back

The same with the older version.  The script then starts with the edge and the
page, because an old server may lack what a newer page needs.  It does so too
when the address already shows the wanted version: after a deployment that
stopped halfway, some services may be newer.

A version whose services, addresses or files are not those of `main` is refused
before any change; versions up to 0.7.0, which have a Python server and the levels
in `config.json`, are such.  Its own
scripts know it, and this takes them from its tag:

```bash
scripts/go_back.sh runner 0.6.0
```

The workflow does so by itself.  In the other direction `scripts/deploy.sh`
removes the Python server, after the edge has been replaced.

The settings of the services come from `compose.yaml` on `main`, not from the
old version, unless its own scripts deploy it.  If an old image does not know a new setting, going back needs
a change there first.

To rehearse it, start the workflow `Deploy` with the host `runner`, the newer
version, and the older one in "go back to": both are deployed one after the
other on the same machine.  A real host refuses the second version, because
going back there is a deployment with a consent of its own.

## When a deployment fails

| Message | What is running | What to do |
|---|---|---|
| `is not published`, `has no config.json`, `has no levels-v1.json`, `has no image of the edge` | As before | Choose another version; the job `release` of that version may have failed |
| `has other services, addresses or files` | As before | Run the command that the message names |
| `cannot be read`, `the registry does not give` | As before | Try again; if it stays, look whether the package is public |
| `was not changed, or does not work`, after `Changed to …` | A mix: the services named there are new | Read the reason above it. Run the same version again, or the version before |
| `does not show` | All services were changed, but the address shows something else | Look at the services on the host; run it again |
| `shows …, but does not work` | All services were changed, and one of them is not that of the version or does not answer | Read the check that failed; run it again, or go back |
| `is not safe for the internet` | The new version, without HTTPS only or with open routes | Go back, or take the site offline; then look at the proxy of the host |

Running the script again is always safe: it replaces all three services.

## A new host

A host is a script `deploy/hosts/NAME.sh`; `runner.sh` is the example.  It has
four commands and exits with an error if one did not work:

| Command | What it does |
|---|---|
| `prepare` | Creates what the services need around them, if anything.  Called before every deployment |
| `address` | Prints `URL=https://…`; if needed also `HTTP=` (the address without HTTPS) and `CA=` (a file with a certificate authority that is not public) |
| `start SERVICE IMAGE [NAME=VALUE…]` | Replaces the service (`api-rust`, `web` or `edge`) by this image with these settings, and waits until it runs |
| `stop SERVICE` | Removes the service.  Without it nothing happens, and that is no error |

It adds the settings that only it knows: for `edge` the addresses of the
services and `TRUSTED_PROXIES`, for `api-rust` `GOMOKU_API__TRUSTED_PROXIES` if
the edge is not in a private network.  Only the edge gets a public address.

To go back to a version up to 0.7.0, its scripts also call `start api`, for the
Python server.  So `start` takes any name of a service, and tells the edge the
address of that one in `API_HOST` and `API_PORT` if it is not `api:8000`.

Then add the name to the options in `.github/workflows/deploy.yml`, and in the
[settings of the repository](https://github.com/dominik-skorka/gomoku-deploy/settings/environments)
an environment of the same name: Dominik as required reviewer, only the branch
`main`, and the keys as its secrets.  The workflow passes each key to the
script as a variable.  Keys are never in this repository or in a log.

Questions to answer first:

- [ ] Which images can it run: from GHCR by digest, or only from a registry of its own?  Does a deployment name a digest or a tag?
- [ ] Can services reach each other privately, under which names and ports?
- [ ] How are environment variables and secrets set, and does a change restart the service?
- [ ] Does it check the health of a container, over HTTP or with the check in the image, and restart it?
- [ ] What does its proxy do with `X-Forwarded-For`: replace it, or append to it?  From which addresses does it come?
- [ ] Does it send `X-Forwarded-Proto`?  Without it the public form redirects for ever.
- [ ] Does it redirect HTTP to HTTPS itself?
- [ ] What is the longest request?  A move takes up to 10 s, waiting included up to 21 s.
- [ ] How much CPU and memory does a service get, and what does it cost?
- [ ] How many instances does it start?  Limits are in the memory of one.
- [ ] How long does it keep logs?  They have the addresses of visitors.
- [ ] What happens to requests while a service is replaced?

After the first deployment check by hand, because it uses up the limit of the
address it runs from: more than 60 moves in a minute, each with another
invented `X-Forwarded-For`, have to end with status 429.  Otherwise `TRUSTED_PROXIES` is wrong.  From a second network the
site still answers.

<!-- The other repositories still link to the old heading. -->
<a name="when-the-weekly-check-finds-a-vulnerability"></a>

## When the daily check finds a vulnerability

The workflow
[Vulnerabilities](https://github.com/dominik-skorka/gomoku-deploy/actions/workflows/vulnerabilities.yml)
looks every day for known vulnerabilities in the three images of the website, in
the crates of the Rust server and in `tools/e2e`.  GitHub sends an e-mail each time
it fails, so every day until the vulnerability is repaired or has an exception.  The page of the run
lists what it found; "To repair" marks what made it fail: in an image a serious
vulnerability (CVSS 7 or more) that has a fix, in the crates and in the packages of
`tools/e2e` every one.  "No score" means that nobody has rated it: neither OSV, nor
its author, nor GitHub.  With a fix it counts as serious, until somebody has read it.
"Source" says who published it: the database OSV, or only the author of
the package so far.  Packages without a known repository on GitHub are named
below the table; for them only OSV was asked.

| Where | What to do |
|---|---|
| `edge` | A new build takes the updates of Alpine.  If the package is in Caddy, take a newer Caddy in `compose.yaml` and `deploy/edge/Dockerfile`.  If the newest is built with the same Go, or the same faulty module: an exception, or our own build of Caddy |
| `api-rust`, `web` | The same in the repository of the component, then a release of it and its new pin here |
| `python`, `python/openssl` or `python/sqlite` | Only in the check of `gomoku`: all three belong to one build of Python.  A newer one comes with a newer `uv` in its Dockerfile |
| `crates` | A newer crate in `Cargo.lock` of `gomoku-rs`; then as above |
| `tools/e2e` | Take a newer version of the package in `package.json` and `pnpm-lock.yaml`.  It is not on a host, so nothing has to be released |

After a change of an image release the website and deploy it: until then the old images run.  If
there is no newer version to take, or the website does not use the part with
the fault, add an exception with a reason and a last day to
`actions/known-vulnerabilities/osv-scanner.toml`.  Any number of the
vulnerability will do (GHSA, CVE, GO …), whichever source found it.  An author's
advisory whose package or version range cannot be read counts as found: look at
it, and add an exception if our version is not affected.  The daily checks of
`gomoku`, `gomoku-rs` and `gomoku-web` read the same file, but at the commit that
their `vulnerabilities.yml` names: a new exception needs a newer commit there.

The run says "the scanner ended with …" or that something "cannot be read" when the
scan itself did not work; then nothing is known, so start it again.  "Has no such
release" means that the version of Python, OpenSSL or SQLite in the image has no tag in
its repository on GitHub.  GitHub
stops scheduled runs when nothing was
committed for 60 days; the page of the workflow says so and has a button to
start them again.

## Replace a key

1. Create a new key at the host.
2. Put it into the environment of the repository in place of the old one.
3. Deploy the running version again.
4. Delete the old key at the host.

If a key got into a log, a commit or a message, delete it at the host first.
