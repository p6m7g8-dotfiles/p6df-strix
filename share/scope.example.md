# Scope for a Strix run (example)

Copy this file, fill in every field, and pass it with `--scope`:

    strix-run --scope my-scope.md --target http://localhost:8080 --dry-run

How strix-run reads it:

- Every field below is required. A missing or empty field stops the run.
- Each entry goes on its own `- ` line under In scope or Out of scope.
- Every target must match an In scope entry, and must not match an Out of scope entry.
- Hosts are compared in lower case, without the default port (80 for http, 443 for https, and 443 for a bare domain) or a trailing dot. Any other port must match.
- An In scope entry written with `http://` or `https://` admits that scheme only. A bare domain or IP entry admits any scheme. An Out of scope entry excludes every scheme. A bare domain target is scanned as https; a bare IP target without a port is scanned as a whole host, so only a bare IP entry admits it.
- An entry with no path admits its host only, never its subdomains.
- An entry with a path admits that path and the paths below it: `/example-org/example-repo` admits `/example-org/example-repo/src`, never `/example-org/example-repo2`.
- Local directories are absolute paths. A target must be that directory or a directory below it, after symlinks and `..` are resolved. `/`, your home folder and any folder above it are refused as In scope entries.
- An IPv4 address admits the same address only.
- Wildcards, CIDR ranges, IPv6 addresses, git@ addresses and API spec files are refused.
- Out of scope takes `- none` when there is nothing to exclude.

Authorized by: Example Owner
Date: 2027-01-01

In scope:
- http://localhost:8080
- https://app.example.test
- https://code.example.test/example-org/example-repo

Out of scope:
- https://app.example.test/admin
