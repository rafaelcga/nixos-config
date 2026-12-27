"""SoulSync's WSGI entrypoint (its wsgi.py), patched: see each function."""

import functools
import hashlib
import json
import logging
import time
from pathlib import Path

logger = logging.getLogger("soulsync.patches")

SPOTIFY_BAN_FILE = Path("/app/data/spotify_ban.json")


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


def install():
    from core.startup_application import StartupApplication  # ty: ignore[import-not-found]

    load = StartupApplication._load

    def load_trusting_tidal(self, loader):
        def load_app():
            # Migrates the data folder, which must precede the settings `trust_tidal` imports
            import web_server  # noqa: F401  # ty: ignore[import-not-found]

            try:
                trust_tidal()
                logger.info("Tidal downloads pass AcoustID verification")
            except Exception:
                logger.exception(
                    "Tidal downloads are not trusted: SoulSync's verifier changed"
                )
            return loader()

        load(self, load_app)

    StartupApplication._load = load_trusting_tidal


# The image follows `latest`: an upstream change must not keep SoulSync from starting
try:
    respect_spotify_bans()
    logger.info("Spotify's bans are waited out in full")
except Exception:
    logger.exception("Spotify's bans are guessed: spotipy changed")

try:
    install()
except Exception:
    logger.exception("Tidal downloads are not trusted: SoulSync's startup changed")

from wsgi import application  # noqa: F401  # ty: ignore[import-not-found]
