# cloudflared

Runs the Cloudflare Tunnel `ilkerbalcilar`, the ingress for every Cloudflare-proxied hostname on the droplet. The apps and static sites go to kamal-proxy on `127.0.0.1:3100`, which listens on loopback only, so a request to the droplet's IP cannot reach them: it has to come through the tunnel.

The tunnel is remotely managed: its ingress rules and the DNS records (proxied CNAMEs to `<tunnel id>.cfargotunnel.com`) live in Cloudflare, in the ilkerbalcilar account. Host networking is needed to reach the loopback ports; the exception is in `scripts/policy-exceptions.txt`.
