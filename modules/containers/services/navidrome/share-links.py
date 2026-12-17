"""Redirect Navidrome shares of one song or album to song.link.

song.link offers the release on every streaming platform, found from the platform
IDs SoulSync tags files with. Anything else gets a 404, which Caddy answers with
Navidrome's own share page.
"""

import logging
import os
import re
import sqlite3
from contextlib import closing
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import override

import mutagen  # ty: ignore[import-not-found]  # provided by the Nix python env

DATABASE = f"file:{os.environ['NAVIDROME_DB']}?mode=ro"
PORT = int(os.environ["PORT"])

log = logging.getLogger("share-links")

# Tags tried in order, with song.link's prefix for each platform
SONG_IDS = (
    ("spotify_track_id", "s"),
    ("deezer_track_id", "d"),
    ("tidal_track_id", "t"),
    ("itunes_track_id", "i"),
)
ALBUM_IDS = (
    ("spotify_album_id", "s"),
    ("deezer_album_id", "d"),
    ("itunes_album_id", "i"),
)
# Per share type: the media_file column of its ID, the tags to try and song.link's host
RESOURCES = {
    "song": ("id", SONG_IDS, "song.link"),
    "album": ("album_id", ALBUM_IDS, "album.link"),
}
WANTED = frozenset(tag for tag, _ in SONG_IDS + ALBUM_IDS)

SHARE_PATH = re.compile(r"/share/([A-Za-z0-9_-]+)")
PLATFORM_ID = re.compile(r"[A-Za-z0-9]+")

# Expired shares are left to Navidrome; a date SQLite can't parse counts as unexpired
SHARE_QUERY = """
    SELECT resource_type, resource_ids FROM share
    WHERE id = ? AND (expires_at IS NULL OR julianday(expires_at) IS NULL
                      OR julianday(expires_at) > julianday('now'))
"""
FILES_QUERY = """
    SELECT library.path, media_file.path FROM media_file
    JOIN library ON library.id = media_file.library_id
    WHERE media_file.{column} = ? AND NOT media_file.missing
    ORDER BY media_file.disc_number, media_file.track_number
"""


def first_text(value: object) -> str:
    """Return a tag's first value, whichever container format it comes from."""
    if isinstance(value, list):
        value = value[0] if value else ""
    if text := getattr(value, "text", None):  # ID3 frame
        value = text[0]
    if isinstance(value, bytes):  # MP4 freeform atom
        value = value.decode(errors="replace")
    return str(value).strip()


def platform_ids(path: Path) -> dict[str, str]:
    """Return a file's platform ID tags, by lowercase name without format prefixes."""
    audio = mutagen.File(path)
    if audio is None or audio.tags is None:
        return {}
    found: dict[str, str] = {}
    for key, value in audio.tags.items():
        name = key.rsplit(":", 1)[-1].lower()
        if name in WANTED and PLATFORM_ID.fullmatch(text := first_text(value)):
            found.setdefault(name, text)
    return found


def song_link(share_id: str) -> str | None:
    """Return the song.link URL for a share, if it has one."""
    # Closed before reading tags: an open read holds back Navidrome's WAL checkpoints
    with closing(sqlite3.connect(DATABASE, uri=True)) as db:
        share = db.execute(SHARE_QUERY, (share_id,)).fetchone()
        if share is None or share[0] not in RESOURCES or "," in share[1]:
            return None
        column, wanted, host = RESOURCES[share[0]]
        query = FILES_QUERY.format(column=column)
        files = db.execute(query, (share[1],)).fetchall()
    # Album IDs: from the first track that has one
    for library, path in files:
        found = platform_ids(Path(library, path))
        for tag, prefix in wanted:
            if tag in found:
                return f"https://{host}/{prefix}/{found[tag]}"
    return None


class Handler(BaseHTTPRequestHandler):
    """Redirect share pages that have a song.link URL; 404 for the rest."""

    def do_GET(self) -> None:
        """Answer a share page with a redirect or a 404."""
        url = None
        if match := SHARE_PATH.fullmatch(self.path.partition("?")[0]):
            try:
                url = song_link(match[1])
            except Exception:
                log.exception("Share %s", match[1])
        self.send_response(HTTPStatus.FOUND if url else HTTPStatus.NOT_FOUND)
        if url:
            self.send_header("Location", url)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_HEAD(self) -> None:
        """Answer like GET: link unfurlers may check first."""
        self.do_GET()

    @override
    def log_message(self, format: str, *args: object) -> None:
        """Skip request logs: Caddy writes them."""


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    ThreadingHTTPServer(("", PORT), Handler).serve_forever()
