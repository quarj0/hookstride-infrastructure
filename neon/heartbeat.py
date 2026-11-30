import sys
from pathlib import Path
from urllib.parse import urlsplit
from urllib.request import build_opener, HTTPRedirectHandler

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None

try:
    url = Path(sys.argv[1]).read_text().strip()
    p = urlsplit(url)
    if p.scheme != "https" or not p.hostname or p.username or p.password:
        raise ValueError
    with build_opener(NoRedirect()).open(url, timeout=15) as response:
        if not 200 <= response.status < 300:
            raise ValueError
    print("Synchronization heartbeat: PASSED")
except Exception:
    raise SystemExit("Synchronization committed; heartbeat missing or failed.") from None
