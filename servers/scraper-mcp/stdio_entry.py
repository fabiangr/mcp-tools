"""stdio entry point for scraper-mcp.

Upstream's ``__main__`` accepts only 'streamable-http' and 'sse' via argparse,
although ``run_server()`` itself supports 'stdio'. Calling it directly keeps the
upstream code unchanged and lets the sandbox expose the server over stdio.

Upstream version and commit are pinned in ../.lock.json.
"""

from scraper_mcp.server import run_server

if __name__ == "__main__":
    run_server(transport="stdio")
