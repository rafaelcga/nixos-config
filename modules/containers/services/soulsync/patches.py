"""SoulSync's WSGI entrypoint (its wsgi.py), patched: see each function."""

import copy
import functools
import hashlib
import inspect
import json
import logging
import re
import threading
import time
from pathlib import Path

logger = logging.getLogger("soulsync.patches")

SPOTIFY_BAN_FILE = Path("/app/data/spotify_ban.json")
SPOTIFY_QUOTA_FILE = Path("/app/data/spotify_album_quota.json")
# Of about 100 a day; the rest is for pages opened in the UI
BACKGROUND_ALBUM_LISTS = 70
USED_UP = 1_000_000


def respect_spotify_bans():
    """Wait out Spotify's bans in full, across restarts.

    Spotify bans an app for up to a day. SoulSync guesses 4 h, as spotipy hides the real time, and
    forgets it on restart: it called again while banned, which drew further bans.
    """
    import spotipy  # ty: ignore[import-not-found]

    # Codes spotipy retries: with SoulSync's `retries=0` it never does, but still replaces those
    # responses (5xx too) with a 429 lacking `Retry-After`
    spotipy.Spotify.default_retry_codes = ()

    call = spotipy.Spotify._internal_call

    def app_id(client):
        client_id = getattr(client.auth_manager, "client_id", None) or ""
        return hashlib.sha256(client_id.encode()).hexdigest()

    def ban_left(client):
        try:
            ban = json.loads(SPOTIFY_BAN_FILE.read_text())
            return (
                int(ban["until"] - time.time()) if ban["app"] == app_id(client) else 0
            )
        except (OSError, ValueError, KeyError, TypeError):
            return 0

    @functools.wraps(call)
    def _internal_call(self, method, url, payload, params):
        # The profile stays reachable: signing in checks it
        if url.strip("/") != "me" and (left := ban_left(self)) > 0:
            raise spotipy.SpotifyException(
                429, -1, f"{url}:\n still banned", headers={"Retry-After": str(left)}
            )
        try:
            return call(self, method, url, payload, params)
        except spotipy.SpotifyException as error:
            wait = str((error.headers or {}).get("Retry-After", ""))
            # Shorter waits aren't bans: SoulSync handles them
            if error.http_status == 429 and wait.isdecimal() and int(wait) > 60:
                logger.warning("Spotify banned this app for %s s (%s)", wait, url)
                ban = {"app": app_id(self), "until": time.time() + int(wait)}
                try:
                    SPOTIFY_BAN_FILE.write_text(json.dumps(ban))
                except OSError:
                    logger.exception("Spotify's ban will be forgotten on restart")
            raise

    spotipy.Spotify._internal_call = _internal_call


def trust_tidal():
    """Pass Tidal downloads whatever AcoustID says.

    It names some recordings unlike Tidal ('Suite Sevilla: Cuaderno 1 "El Real": Feria' for
    'Feria'), so right files were quarantined and replaced by worse Soulseek ones.
    """
    # `core`, `web_server` and `wsgi` only exist in the image
    from core.acoustid_verification import (  # ty: ignore[import-not-found]
        AcoustIDVerification,
        VerificationResult,
    )

    verify = AcoustIDVerification.verify_audio_file

    # The lookup still runs: the library scan accepts files whose recording IDs match the import's
    @functools.wraps(verify)
    def verify_audio_file(
        self, audio_file_path, title, artist, context=None, *args, **kwargs
    ):
        result, message = verify(
            self, audio_file_path, title, artist, context, *args, **kwargs
        )
        source = (context or {}).get("_download_username")
        if source == "tidal" and result in (
            VerificationResult.FAIL,
            VerificationResult.SKIP,
        ):
            logger.info("Trusting Tidal for '%s' by '%s': %s", title, artist, message)
            return (
                VerificationResult.PASS,
                f"Trusted source (Tidal). AcoustID: {message}",
            )
        return result, message

    AcoustIDVerification.verify_audio_file = verify_audio_file


def drop_repeated_tracks():
    """Keep one of each track that Deezer lists twice.

    It repeats some albums' whole track list ('Paseo De Gracia'). SoulSync files the repeats under
    made-up discs, wants them forever and splits the album's files over those discs' folders.
    """
    from core.deezer_client import DeezerClient  # ty: ignore[import-not-found]
    from core.library2 import completeness  # ty: ignore[import-not-found]

    def unique(tracks):
        seen = set()
        kept = []
        for track in tracks:
            isrc = track.get("isrc") or (track.get("external_ids") or {}).get("isrc")
            key = (track.get("disc_number") or 1, track.get("track_number"), isrc)
            if isrc and key in seen:
                continue
            seen.add(key)
            kept.append(track)
        return kept

    get_album_tracks = DeezerClient.get_album_tracks

    @functools.wraps(get_album_tracks)
    def get_unique_album_tracks(self, album_id):
        result = get_album_tracks(self, album_id)
        if not result or not result.get("items"):
            return result
        items = unique(result["items"])
        return {**result, "items": items, "total": len(items)}

    DeezerClient.get_album_tracks = get_unique_album_tracks

    # Lists saved before this patch still hold the repeats
    snapshot_tracks = completeness._snapshot_tracks

    @functools.wraps(snapshot_tracks)
    def unique_snapshot_tracks(snapshot, reference):
        tracks = snapshot_tracks(snapshot, reference)
        return unique(tracks) if tracks else tracks

    completeness._snapshot_tracks = unique_snapshot_tracks


def album_quota():
    """Count of Spotify's artist album lists today, and when it restarts."""
    try:
        quota = json.loads(SPOTIFY_QUOTA_FILE.read_text())
        # Presumably a day from its first call: the last block ended then
        if time.time() < quota["resets"]:
            return {"used": int(quota["used"]), "resets": quota["resets"]}
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return {"used": 0, "resets": time.time() + 86400}


def spare_spotify_quota():
    """Ration Spotify's artist album lists, and stop only those when they run out.

    Personal apps get daily quotas per group of endpoints, unpublished. `artists/{id}/albums` has
    the smallest: it ran out here after 97, 98 and 101 calls whatever their pace, and after about
    100 in github.com/Oblivios/NewReleases/pull/16, where the others still worked. Albums, tracks
    and artists share about 440 (github.com/luispflamminger/your_spotify/pull/9). SoulSync stopped
    using Spotify altogether for the day.
    """
    import spotipy  # ty: ignore[import-not-found]
    from flask import has_request_context  # ty: ignore[import-not-found]

    call = spotipy.Spotify._internal_call
    album_list = re.compile(r"(^|/)artists/[^/]+/albums/?($|\?)")
    lock = threading.Lock()

    def save(quota):
        try:
            SPOTIFY_QUOTA_FILE.write_text(json.dumps(quota))
        except OSError:
            logger.exception("Spotify's album quota is not counted")

    def refusal(url, why):
        # A 429 would stop every other Spotify call. SoulSync takes a 404 as no albums and asks its
        # next source, but any other error as a reason not to
        return spotipy.SpotifyException(404, -1, f"{url}:\n {why}")

    @functools.wraps(call)
    def _internal_call(self, method, url, payload, params):
        if not album_list.search(url):
            return call(self, method, url, payload, params)
        with lock:
            quota = album_quota()
            if quota["used"] >= USED_UP:
                raise refusal(url, "today's artist album lists are used up")
            if quota["used"] >= BACKGROUND_ALBUM_LISTS and not has_request_context():
                raise refusal(
                    url, "the remaining artist album lists are kept for the UI"
                )
            save({**quota, "used": quota["used"] + 1})
        try:
            return call(self, method, url, payload, params)
        except spotipy.SpotifyException as error:
            wait = str((error.headers or {}).get("Retry-After", ""))
            if error.reason != "QUOTA_EXCEEDED" or not wait.isdecimal():
                raise
            logger.warning(
                "Spotify's artist album lists ran out after %d calls, for %s s",
                quota["used"],
                wait,
            )
            with lock:
                save({"used": USED_UP, "resets": time.time() + int(wait)})
            raise refusal(url, "today's artist album lists are used up") from error

    spotipy.Spotify._internal_call = _internal_call


def list_albums_without_login():
    """Open Spotify's artist pages from its public site once the album lists are used up.

    Those pages ask no other source. SoulSync does this itself, but only while Spotify is banned.
    """
    from core.spotify_client import SpotifyClient  # ty: ignore[import-not-found]

    get_albums = SpotifyClient.get_artist_albums
    # Raises now, rather than on every page, if SoulSync renames it
    free_available = SpotifyClient._free_available

    @functools.wraps(get_albums)
    def get_artist_albums(self, *args, **kwargs):
        albums = get_albums(self, *args, **kwargs)
        if albums or album_quota()["used"] < USED_UP or not free_available(self):
            return albums
        # A copy, as the client is shared and its other calls still work
        client = copy.copy(self)
        client._budget_exhausted_use_free = True
        return get_albums(client, *args, **kwargs)

    SpotifyClient.get_artist_albums = get_artist_albums


def shrink_discover_refill():
    """Refill the Discover page from fewer similar artists each night.

    50 artists with 10 albums each took both quotas (see `spare_spotify_quota`).
    """
    from core.watchlist_scanner import (  # ty: ignore[import-not-found]
        WatchlistScanner,
    )

    # Artists rotate as Discover shows them, and their tracks stay for a year
    limits = {"top_artists_limit": 10, "albums_per_artist": 4}
    populate = WatchlistScanner.populate_discovery_pool
    # Raises now, rather than every night, if SoulSync renames them
    inspect.signature(populate).bind_partial(**limits)

    @functools.wraps(populate)
    def populate_discovery_pool(self, *args, **kwargs):
        return populate(self, *args, **{**limits, **kwargs})

    WatchlistScanner.populate_discovery_pool = populate_discovery_pool


def install():
    from core.startup_application import StartupApplication  # ty: ignore[import-not-found]

    load = StartupApplication._load

    def load_patched(self, loader):
        def load_app():
            # Migrates the data folder, which must precede the settings these patches import
            import web_server  # noqa: F401  # ty: ignore[import-not-found]

            try:
                trust_tidal()
                logger.info("Tidal downloads pass AcoustID verification")
            except Exception:
                logger.exception(
                    "Tidal downloads are not trusted: SoulSync's verifier changed"
                )
            try:
                drop_repeated_tracks()
                logger.info("Deezer's repeated tracks are dropped")
            except Exception:
                logger.exception("Deezer's repeated tracks stay: SoulSync changed")
            try:
                list_albums_without_login()
                logger.info("Spotify's artist pages outlast its quota")
            except Exception:
                logger.exception(
                    "Spotify's artist pages fail without quota: SoulSync changed"
                )
            try:
                shrink_discover_refill()
                logger.info("Discover is refilled from fewer artists")
            except Exception:
                logger.exception("Discover uses up Spotify's quota: SoulSync changed")
            return loader()

        load(self, load_app)

    StartupApplication._load = load_patched


# The image follows `latest`: an upstream change must not keep SoulSync from starting
# Before the bans' patch, which would store a used-up quota as a ban on every call
try:
    spare_spotify_quota()
    logger.info("Spotify's artist album lists are rationed")
except Exception:
    logger.exception("Spotify's artist album lists may run out: a library changed")

try:
    respect_spotify_bans()
    logger.info("Spotify's bans are waited out in full")
except Exception:
    logger.exception("Spotify's bans are guessed: spotipy changed")

try:
    install()
except Exception:
    logger.exception("SoulSync's startup changed: only Spotify's bans are patched")

from wsgi import application  # noqa: F401  # ty: ignore[import-not-found]
