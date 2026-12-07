# syntax=docker/dockerfile:1

# Cirrus (https://github.com/ascorbic/cirrus) is a single-user PDS for
# Cloudflare Workers, and upstream publishes no image. This one serves the npm
# release of @getcirrus/pds that the tag names with `wrangler dev`: workerd,
# with Durable Object and R2 storage kept in the container (--persist-to /data).
#
# The account is fixed by the worker's vars. entrypoint.sh writes .dev.vars
# from the container's environment: DID, HANDLE, PDS_HOSTNAME, AUTH_TOKEN,
# SIGNING_KEY, SIGNING_KEY_PUBLIC, JWT_SECRET, PDS_PASSWORD (hashed with bcrypt
# into PASSWORD_HASH) and, optionally, SPACES_ENABLED, SPACES_KEM_KEY,
# SPACES_KEM_KEY_PUBLIC, RELAYS and INITIAL_ACTIVE. It serves on port 3000.
#
# PLC_URL (stopgap): Cirrus 0.20.x hardcodes https://plc.directory. When
# PLC_URL is set, entrypoint.sh rewrites that URL in the installed package
# before wrangler bundles it, so test stacks can use their own directory. This
# goes away once Cirrus takes a PLC URL setting of its own.

ARG UPSTREAM_REF
ARG UPSTREAM_SHA

FROM debian:trixie-slim AS src
RUN apt-get update && apt-get install -y --no-install-recommends git ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ARG UPSTREAM_REF
ARG UPSTREAM_SHA
RUN set -eu; \
    if [ -z "${UPSTREAM_REF}" ] || [ -z "${UPSTREAM_SHA}" ]; then \
      echo "ERROR: UPSTREAM_REF and UPSTREAM_SHA are both required." >&2; \
      echo "Resolve the commit with" >&2; \
      echo "'git ls-remote https://github.com/ascorbic/cirrus.git refs/tags/@getcirrus/pds@<version>'" >&2; \
      echo "and pass both with --build-arg." >&2; \
      exit 1; \
    fi; \
    git init --quiet /src; \
    git -C /src fetch --quiet --depth 1 https://github.com/ascorbic/cirrus.git "${UPSTREAM_REF}"; \
    actual="$(git -C /src rev-parse 'FETCH_HEAD^{commit}')"; \
    if [ "$actual" != "${UPSTREAM_SHA}" ]; then \
      echo "ERROR: ${UPSTREAM_REF} points at $actual, not ${UPSTREAM_SHA}." >&2; \
      exit 1; \
    fi; \
    git -C /src checkout --quiet "$actual"; \
    sed -n 's/^[[:space:]]*"version": "\([^"]*\)".*/\1/p' /src/packages/pds/package.json | head -1 > /version; \
    test -s /version

FROM node:24-trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /worker
COPY --from=src /version /version
# wrangler is pinned; @getcirrus/pds is the version the tag released.
RUN set -eu; \
    version="$(cat /version)"; \
    printf '{"name":"cirrus","private":true,"type":"module","dependencies":{"@getcirrus/pds":"%s","wrangler":"4.171.0"}}\n' "$version" > package.json; \
    npm install --no-audit --no-fund; \
    npm cache clean --force; \
    grep -q 'https://plc.directory' node_modules/@getcirrus/pds/dist/index.js \
      || { echo "ERROR: @getcirrus/pds $version no longer has https://plc.directory to rewrite; revisit PLC_URL in entrypoint.sh." >&2; exit 1; }

# The worker as create-pds scaffolds it.
COPY <<'EOF' /worker/src/index.ts
export { default, AccountDurableObject, SpaceDurableObject, SpaceIndexDurableObject } from "@getcirrus/pds";
EOF
COPY <<'EOF' /worker/wrangler.jsonc
{
	"name": "cirrus",
	"main": "src/index.ts",
	"compatibility_date": "2025-12-02",
	"compatibility_flags": ["nodejs_compat"],
	"durable_objects": {
		"bindings": [
			{ "name": "ACCOUNT", "class_name": "AccountDurableObject" },
			{ "name": "SPACES", "class_name": "SpaceDurableObject" },
			{ "name": "SPACES_INDEX", "class_name": "SpaceIndexDurableObject" }
		]
	},
	"migrations": [
		{ "tag": "v1", "new_sqlite_classes": ["AccountDurableObject"] },
		{ "tag": "v2", "new_sqlite_classes": ["SpaceDurableObject", "SpaceIndexDurableObject"] }
	],
	"r2_buckets": [{ "binding": "BLOBS", "bucket_name": "pds-blobs" }]
}
EOF
COPY --chmod=755 <<'EOF' /entrypoint.sh
#!/bin/sh
set -eu
cd /worker
if [ -n "${PLC_URL:-}" ]; then
  # Stopgap until Cirrus takes a PLC URL setting (see the Dockerfile).
  sed -i "s#https://plc.directory#${PLC_URL}#g" node_modules/@getcirrus/pds/dist/index.js
fi
PASSWORD_HASH=$(node -e 'console.log(require("bcryptjs").hashSync(process.argv[1], 10))' "${PDS_PASSWORD:?PDS_PASSWORD is required}")
{
  for k in DID HANDLE PDS_HOSTNAME AUTH_TOKEN SIGNING_KEY SIGNING_KEY_PUBLIC JWT_SECRET SPACES_ENABLED SPACES_KEM_KEY SPACES_KEM_KEY_PUBLIC RELAYS INITIAL_ACTIVE; do
    eval "v=\${$k:-}"
    if [ -n "$v" ]; then printf '%s=%s\n' "$k" "$v"; fi
  done
  printf 'PASSWORD_HASH=%s\n' "$PASSWORD_HASH"
} > .dev.vars
exec npx wrangler dev --ip 0.0.0.0 --port 3000 --persist-to /data --show-interactive-dev-session=false
EOF
ENV WRANGLER_SEND_METRICS=false CI=true
EXPOSE 3000
ENTRYPOINT ["/entrypoint.sh"]
