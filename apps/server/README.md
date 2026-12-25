# The website and server

Accounts, the list of a person's iPads, the mailbox for changes an iPad was
asleep for, and the site. It keeps no notebooks.

## Try it

Needs Rust 1.91 or later, Node 22 or later, and Docker for the database.

```bash
docker compose up --detach --wait
```

```bash
npm --prefix web ci
```

```bash
npm --prefix web run build
```

```bash
cargo run -- start
```

It's at `http://localhost:5150`. An account takes an invitation, which this
prints as a link:

```bash
cargo run -- task invite
```

No email leaves a development server, so **Forgot your password?** sends
nothing. The tests read the message instead.

The pages are React, in `web/`, on the same stack as the Convoy panel: Vite,
TanStack Router and Query, Tailwind, and React Hook Form with Zod. While working
on them, leave the server running and open the address this prints. It shows a
change as you save it:

```bash
npm --prefix web run dev
```

The homepage, the guide and the privacy page are written out whole when they're
built, so they can be read without a script. `src/controllers/pages.rs` says
which page an address gets, so a new one goes there too.

iPads reach each other through iroh's relay, which asks this server who may use
it. `relay/development.toml` says how to run one beside it.

## Check it

Each of these needs the database and a build of `web/`:

```bash
cargo test
```

```bash
cargo clippy --all-targets -- -D warnings
```

```bash
npm --prefix web run check
```

A browser against this server:

```bash
npm --prefix web run test:e2e
```

Three iPads against this server and a real relay:

```bash
../../crates/link/tests/with-server
```

## Run it for real

One computer with Docker, two names that point at it, and an account with a
service that sends email. Ports 80 and 443, and 7842 for UDP, have to be open.

```bash
cd apps/server/deploy
cp .env.example .env
```

Fill in `.env`, then:

```bash
docker compose up --detach
```

Caddy gets the certificates by itself. The site may be behind Cloudflare's proxy,
with its SSL mode on **Full (strict)**. The relay may not, because Cloudflare
doesn't pass on UDP: set its name to **DNS only**.

An account takes an invitation:

```bash
docker compose exec server tubernotes-server task invite
```

To update:

```bash
docker compose pull && docker compose up --detach
```

Everything worth keeping is in the `database` volume. Nothing backs it up yet.

Without Docker, `config/production.yaml` names every setting the server takes
from the environment. The ones without a default have to be set, or it doesn't
start. It serves plain HTTP and trusts the last address in `X-Forwarded-For`, so
it goes behind a proxy that does TLS, and nothing else may reach its port.

## Release it

A release has a version of its own, apart from the app's. Set `version` in
`Cargo.toml` and let `cargo check` write it to `Cargo.lock`. Commit that as
`chore(server): 1.2.3`, push it to `main`, and tag it:

```bash
git tag -a server-v1.2.3 -m 1.2.3 && git push origin server-v1.2.3
```

GitHub tests it and publishes the image as `1.2.3` and `latest`. A push to `main`
is only tested.

## Update it from GitHub

A release can also update a server on your tailnet. Run `prepare` on it as root,
from a copy of `deploy/`:

```bash
./prepare
```

That makes `/opt/tubernotes`, with a `.env` to fill in, and a `deploy` user who
may only run `/opt/tubernotes/update`. The update goes back to the build before
if the new one doesn't start.

On GitHub, make an environment called `production` that only tags like
`server-v*` can use.

In Tailscale, make a tag for the runner, `tag:ci-tubernotes`, and one for the
server. Let the first reach the second on port 22, and add an SSH rule from one
to the other for the user `deploy`. Then, under **Trust credentials**, add an
**OpenID Connect** one for GitHub that can write auth keys for
`tag:ci-tubernotes`. Its subject is what this prints, with
`:environment:production` after it:

```bash
gh api repos/OWNER/REPO/actions/oidc/customization/sub --jq .sub_claim_prefix
```

Nothing here is secret, so these are repository variables:

| Name | |
|---|---|
| `TS_CLIENT_ID` | the credential's client ID |
| `DOMAIN`, `RELAY_DOMAIN` | as in `.env` |
| `DEPLOY_HOST` | the server's name on the tailnet. Without it, nothing is deployed |

To go back to an older version, on the server:

```bash
sudo /opt/tubernotes/update 1.2.3
```
