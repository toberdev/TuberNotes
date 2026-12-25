# The website and server

Accounts, the list of a person's iPads, the mailbox for changes an iPad was
asleep for, and the site. It keeps no notebooks.

## Try it

Needs Rust 1.91 or later, and nothing else: the database is a file.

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

iPads reach each other through iroh's relay, which asks this server who may use
it. `relay/development.toml` says how to run one beside it.

## Check it

```bash
cargo test
```

```bash
cargo clippy --all-targets -- -D warnings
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

Caddy gets the certificates by itself. An account takes an invitation:

```bash
docker compose exec server tubernotes-server task invite
```

To update:

```bash
docker compose pull && docker compose up --detach
```

Everything worth keeping is in the `data` volume. Nothing backs it up yet.

Without Docker, `config/production.yaml` names every setting the server takes
from the environment. The ones without a default have to be set, or it doesn't
start. It serves plain HTTP and trusts the last address in `X-Forwarded-For`, so
it goes behind a proxy that does TLS, and nothing else may reach its port.
