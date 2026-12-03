"""Which Host headers the server accepts (ALLOWED_HOSTS).

Kept as a pure function of the environment so it can be tested. A wrong list is easy to
miss: Django then answers every request with a bare "Bad Request (400)", and the reason
("Invalid HTTP_HOST header: ...") appears only in the host's logs.
"""
from urllib.parse import urlparse

LOCAL_DEFAULT = "127.0.0.1,localhost,10.0.2.2"  # PC, and the Android emulator reaching the PC

# Railway runs its health check (railway.json) from this host name.
RAILWAY_HEALTHCHECK = "healthcheck.railway.app"
# Domains Railway generates ("<name>-production.up.railway.app"). Railway only routes a
# request to this server when its domain belongs to this project, so allowing the suffix
# does not let other people's apps reach it.
RAILWAY_SUFFIX = ".up.railway.app"

# Railway sets many RAILWAY_* variables inside its containers; any non-empty one means
# "running on Railway". (Relying on one specific variable is what broke the first deploy.)
RAILWAY_PREFIX = "RAILWAY_"


def _clean_entry(entry):
    """An entry pasted from a browser or dashboard: drop scheme, path and port. A leading '.'
    (subdomain wildcard), '*' and bracketed IPv6 hosts are left as typed."""
    entry = entry.strip()
    if "://" in entry:
        entry = urlparse(entry).netloc
    entry = entry.split("/")[0]
    if not entry.startswith("[") and entry.count(":") == 1:
        entry = entry.split(":")[0]
    return entry.strip()


def _host_only(value):
    """'https://app.up.railway.app:443/x' -> 'app.up.railway.app'. For Railway's own variables,
    which never hold IPv6 (it would be cut at the first colon)."""
    value = (value or "").strip()
    if "://" in value:
        value = urlparse(value).netloc
    return value.split("/")[0].split(":")[0].strip().lower()


def allowed_hosts(environ):
    """DJANGO_ALLOWED_HOSTS (comma separated; empty or unset means the local defaults),
    plus, only when running on Railway: its health-check host, its generated domains and the
    exact public domain it reports. Custom domains go in DJANGO_ALLOWED_HOSTS."""
    configured = environ.get("DJANGO_ALLOWED_HOSTS") or ""
    hosts = [h for h in (_clean_entry(e) for e in configured.split(",")) if h]
    if not hosts:  # unset, empty, or only blanks and commas
        hosts = LOCAL_DEFAULT.split(",")
    if any(key.startswith(RAILWAY_PREFIX) and value for key, value in environ.items()):
        extra = [RAILWAY_HEALTHCHECK, RAILWAY_SUFFIX]
        extra += [_host_only(environ.get(name)) for name in ("RAILWAY_PUBLIC_DOMAIN", "RAILWAY_STATIC_URL")]
        for host in extra:
            if host and host not in hosts:
                hosts.append(host)
    return hosts
