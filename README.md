# pds-test

Container images of atproto PDS implementations and the PLC directory, built
nightly for testing.

| Target | Source | Tracks | Gated |
|---|---|---|---|
| `plc` | did-method-plc | `main` | no |
| `tranquil` | tranquil-pds, with `native-tls-roots` | highest `vX.Y.Z` tag | no |
| `cirrus` | ascorbic/cirrus's npm release, served by `wrangler dev` | tag `@getcirrus/pds@0.20.2` | no |
| `zds` | zat.dev/zds | `main` | yes |
| `pdsjs` | chadtmiller.com/pds.js | `main` | yes |
| `atproto-pds` | ngerakines.me/atproto-crates | `main` | yes |
| `rsky` | blacksky-algorithms/rsky's `rsky-pds`, unreleased | commit `6aeed45c` (head of PR #360) | no |

Images are published to `ghcr.io/happyproto/pds-test/<target>` for amd64 and
arm64.
Each image has three tags:

- `fp-<fingerprint>`: identifies one set of inputs and never moves
- `upstream-<commit>`: the upstream commit the image was built from
- `latest`: the newest image

## When a target is rebuilt

A target is rebuilt when its fingerprint changes. The fingerprint is a hash of
the target's build settings and of the paths listed in its `inputs`, so upstream
commits that touch other paths do not cause a rebuild. The header of
[`scripts/fingerprint.sh`](scripts/fingerprint.sh) describes how it is computed,
including for Rust workspaces.

To compare two commits, fingerprint each one:

```sh
FINGERPRINT_REPO=file:///path/to/clone FINGERPRINT_REV=<commit> scripts/fingerprint.sh <target>
```

Fetching from a local clone requires `uploadpack.allowFilter` and
`uploadpack.allowAnySHA1InWant` to be set in that clone.

## Cirrus

Cirrus is a Cloudflare Worker, and upstream publishes no image.
[`dockerfiles/cirrus.Dockerfile`](dockerfiles/cirrus.Dockerfile) installs the
`@getcirrus/pds` release that the pinned tag names and serves it with
`wrangler dev`. Its header lists the environment variables the image reads.

`PLC_URL` is a stopgap: Cirrus 0.20.x always resolves `did:plc` through
`https://plc.directory`, so when `PLC_URL` is set, the entrypoint rewrites that
URL in the installed package. It goes away once Cirrus has its own setting.

To move to a new release, change the target's `ref` to its tag.

## rsky

rsky publishes no public image, and its spaces work for the 0016 beta is on
the open pull request blacksky-algorithms/rsky#360 (branch `pr-branch-319`),
not on `main`. The target pins that pull request's head commit, so the image
is unreleased work in progress, and builds it with rsky's own
`rsky-pds/Dockerfile`. A new push to the pull request reaches this image only
through a pull request here that moves `ref` to the new commit.

## Pull requests

[`pr.yml`](.github/workflows/pr.yml) builds, for amd64 and without pushing,
each target whose entry in `targets.json` or local Dockerfile the pull request
changes. Only the nightly workflow on `main` publishes images.

## Consumers

When a gated target gets a new image, every repository in `consumers` receives a
`repository_dispatch` event:

```json
{
  "event_type": "pds-test-image",
  "client_payload": {
    "target": "zds",
    "image": "ghcr.io/happyproto/pds-test/zds@sha256:…",
    "fingerprint": "4e5f5b496c125316",
    "upstream": "<commit>",
    "ref": "main",
    "run": "<URL of the workflow run that built the image>"
  }
}
```

Consumers decide whether to test, pin or reject the image. Ungated targets send
no event; consumers use `latest`.

## Adding a target

1. Add an entry to `targets.json`. The `_comment` at the top describes each
   field. Under `inputs`, list every path that affects the image, based on the
   Dockerfile's `COPY` lines and the build. A missing path means changes to it
   are not built; an extra path only causes an extra build. Include a path when
   unsure.
2. Run `scripts/fingerprint.sh <target>`. Check that a docs-only commit keeps
   the fingerprint of its parent and a source commit changes it.
3. Run **Actions → Nightly images → Run workflow** with `targets` set to the new
   target.

If the upstream image is missing something consumers need, add a Dockerfile to
`dockerfiles/` and set `local_dockerfile` instead of `dockerfile`.

## Setup

- `npm ci` installs the TOML parser `scripts/cargo-closure.mjs` uses.
- **`CONSUMER_DISPATCH_TOKEN`** (secret): a token that can send
  `repository_dispatch` events to each repository in `consumers`. A classic
  token needs the `public_repo` scope for public consumers or `repo` for private
  ones. A fine-grained token needs **Contents: Read and write** on each. The
  token's owner needs write access to every consumer. Without this secret, the
  notify job fails.
- **Package visibility**: GitHub creates each package as private. Make each
  `pds-test/<target>` package public after its first publish, so repositories in
  other organizations can pull it.
