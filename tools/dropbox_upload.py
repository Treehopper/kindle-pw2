#!/usr/bin/env python3
"""Upload files or folders from the Mac into the Kindle's Dropbox app folder.

Uses the Mac-only write token in ~/.config/kindle-dropbox/ (app_key, refresh_token_write; see README step 10).
The Kindle itself only has a read-only token.

  dropbox_upload.py book.epub /                          -> /book.epub
  dropbox_upload.py dict/My-Characters /Wörterbücher/    -> /Wörterbücher/My-Characters/...
  dropbox_upload.py --add book.epub /                    -> don't overwrite an existing file (default: overwrite)
"""
import argparse
import json
import os
import urllib.parse
import urllib.request

CONF = os.path.expanduser("~/.config/kindle-dropbox")


def token():
    data = urllib.parse.urlencode({
        "grant_type": "refresh_token",
        "refresh_token": open(f"{CONF}/refresh_token_write").read().strip(),
        "client_id": open(f"{CONF}/app_key").read().strip(),
    }).encode()
    return json.load(urllib.request.urlopen("https://api.dropboxapi.com/oauth2/token", data))["access_token"]


def upload(tok, local, remote, mode):
    req = urllib.request.Request(
        "https://content.dropboxapi.com/2/files/upload", data=open(local, "rb").read(), method="POST",
        headers={"Authorization": f"Bearer {tok}", "Content-Type": "application/octet-stream",
                 # json.dumps escapes non-ASCII (umlauts) as \\uXXXX, as Dropbox requires in this header
                 "Dropbox-API-Arg": json.dumps({"path": remote, "mode": mode, "autorename": False, "mute": True})})
    try:
        r = json.load(urllib.request.urlopen(req, timeout=600))
        print(f"ok   {r['path_display']} ({r['size']} bytes)")
    except urllib.error.HTTPError as e:
        body = e.read().decode()
        print(("exists " if "conflict" in body else "FAIL ") + remote + ("" if "conflict" in body else f": {body[:200]}"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--add", action="store_true", help="never overwrite existing files")
    ap.add_argument("source", nargs="+")
    ap.add_argument("dest", help="folder in the app folder, e.g. / or /Wörterbücher/")
    a = ap.parse_args()
    mode = "add" if a.add else "overwrite"
    dest = "/" + a.dest.strip("/")
    dest = "" if dest == "/" else dest
    tok = token()
    for src in a.source:
        src = src.rstrip("/")
        if os.path.isdir(src):
            base = os.path.basename(src)
            for root, _, files in os.walk(src):
                for fn in sorted(files):
                    if fn.startswith("."):
                        continue
                    local = os.path.join(root, fn)
                    rel = os.path.relpath(local, src).replace(os.sep, "/")
                    upload(tok, local, f"{dest}/{base}/{rel}", mode)
        else:
            upload(tok, src, f"{dest}/{os.path.basename(src)}", mode)


if __name__ == "__main__":
    main()
