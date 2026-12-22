FROM caddy:builder AS builder

# tailscale_auth opens a new tailscaled connection per request and never closes it, until Caddy runs out of file
# handles. Carry the auth.go change from https://github.com/tailscale/caddy-tailscale/pull/148 (one shared client).
# Applied to upstream's newest commit, because the PR branch would downgrade the Tailscale library.
# The greps turn the build red once upstream changes this code: drop this step and the @version=path suffix below if
# #148 or an equivalent fix has merged, otherwise adapt the edit. Hosts keep the last published image meanwhile.
RUN set -eu; \
    module=github.com/tailscale/caddy-tailscale; \
    version=$(go list -m -f '{{.Version}}' "$module@latest"); \
    go mod download "$module@$version"; \
    cp -r "$(go env GOMODCACHE)/$module@$version" /src-caddy-tailscale; \
    cd /src-caddy-tailscale; chmod -R u+w .; \
    { grep -q '^func (ta Auth) Authenticate(' auth.go && [ "$(grep -c 'ta.localclient = new(local.Client)' auth.go)" = 1 ]; } \
      || { echo "ERROR: caddy-tailscale $version changed the code this build patches; the connection leak may be fixed upstream. See the comment above this step in the Dockerfile." >&2; exit 1; }; \
    sed -i 's/ta.localclient = new(local.Client)/ta.localclient = systemLocalClient/' auth.go; \
    printf '\n// Shared by every Auth, so requests and config reloads reuse its connections.\nvar systemLocalClient = new(local.Client)\n' >> auth.go; \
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

FROM caddy:2

COPY --from=builder /usr/bin/caddy /usr/bin/caddy
