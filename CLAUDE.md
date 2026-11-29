# Working rules

Rules from the owner (evropiani). They apply to every evropiani repository
and to every session.

- **Say first when something isn't possible.** If a request can't be done as
  asked (a limit of iOS, Android, the browser or a store, a missing API, a
  sideloading restriction), say so plainly before writing any code, with what
  is possible instead, and wait for an answer. Don't build a partial version
  first.
- **Deploy without asking.** Once a change passes its checks, push it to
  `main` and release it.
- **Settings exports leave out servers and passwords by default.** A server
  export never includes the username or password.
- **No model names** in commits, pull requests or code.

## Secrets, signing and privacy

These apply to every evropiani repository, public or private.

- **Never commit a secret, not even a "public" or test one.** That covers
  signing keys and keystores (`.p12`, `.jks`, `.keystore`, `.p8`, `.pem`,
  `.mobileprovision`), API keys, tokens, passwords, `.env` files and
  backups or databases with personal data. Anyone holding a signing key can
  publish an update that installs over the real app, so a key in a public
  repository is a security hole even when the README calls it public.
- **Keys and credentials live only in GitHub Actions secrets** (and the
  owner's offline backup). Workflows read them from `secrets.*`; a release
  without its secret must stop with an error, never fall back to a key in
  the repository. CI checks that need a key make a throwaway one on the
  runner.
- **Check before every commit:** `git diff --cached` contains no key, token
  or password, and `.gitignore` covers the key and credential file types
  above. If a secret was ever pushed, treat it as leaked: rotate it first,
  then remove it, and tell the owner. Deleting it in a new commit is not
  enough, because it stays in the history.
- **No personal data in public repositories:** no real names other than
  "evropiani", no private email addresses, no home addresses or phone
  numbers, no screenshots showing personal accounts. Commits use the
  GitHub noreply address.
- **Keep the repository tidy:** a one-line GitHub description and topics,
  a README, a LICENSE and a `.gitignore`. Build output, downloaded binaries
  and generated files stay out of git; large binary assets that change
  often belong in release assets or Git LFS, not in the history.
