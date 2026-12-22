FROM caddy:builder AS builder

# tailscale_auth opens a new tailscaled connection per request and never closes it, until Caddy runs out of file
# handles. Carry the auth.go change from https://github.com/tailscale/caddy-tailscale/pull/148 (one shared client).
# Applied to upstream's newest commit, because the PR branch would downgrade the Tailscale library.
# The checksum turns the build red on any upstream change to auth.go, so a fix is noticed and the edit never lands on
# code nobody has read. If upstream now shares one client across config reloads too (#148 does, #140 does not), drop
# this step and the @version=path suffix below; otherwise re-check the edit and update the checksum. Hosts keep the
# last published image meanwhile.
RUN set -eu; \
    module=github.com/tailscale/caddy-tailscale; \
    version=$(go list -m -f '{{.Version}}' "$module@main"); \
    go mod download "$module@$version"; \
    cp -r "$(go env GOMODCACHE)/$module@$version" /src-caddy-tailscale; \
    cd /src-caddy-tailscale; chmod -R u+w .; \
    echo "89ff77e8aeb6254623a321413ec0ca41e9d09efd050b420c4ba28521bbded90b  auth.go" | sha256sum -c - \
      || { echo "ERROR: caddy-tailscale $version changed auth.go; the connection leak may be fixed upstream. See the comment above this step in the Dockerfile." >&2; exit 1; }; \
    sed -i 's/ta.localclient = new(local.Client)/ta.localclient = systemLocalClient/' auth.go; \
    grep -q '^[[:space:]]*ta.localclient = systemLocalClient$' auth.go; \
    printf '\n// Shared by every Auth that asks the local tailscaled, so requests and config reloads reuse its connections.\nvar systemLocalClient = new(local.Client)\n' >> auth.go; \
    echo "$version" > /caddy-tailscale.version

# Do not inherit the builder image's CADDY_VERSION: its tag can lag a Caddy release.
RUN xcaddy build latest \
    --with github.com/caddy-dns/cloudflare \
    --with github.com/mholt/caddy-ratelimit \
    --with github.com/porech/caddy-maxmind-geolocation \
    --with "github.com/tailscale/caddy-tailscale@$(cat /caddy-tailscale.version)=/src-caddy-tailscale" \
    --with github.com/WeidiDeng/caddy-cloudflare-ip \
	# Follow the bouncer's default branch like the other modules; CI fingerprints resolved versions
	# and checks that all required module IDs remain in the image.
	--with github.com/hslatman/caddy-crowdsec-bouncer/http@main \
	--with github.com/hslatman/caddy-crowdsec-bouncer/appsec@main \
	--with github.com/hslatman/caddy-crowdsec-bouncer/layer4@main

# Go skips the replacement above without an error if another plugin ever selects a different caddy-tailscale version.
RUN /usr/bin/caddy build-info | grep '=>.*/src-caddy-tailscale'

FROM caddy:2

COPY --from=builder /usr/bin/caddy /usr/bin/caddy
