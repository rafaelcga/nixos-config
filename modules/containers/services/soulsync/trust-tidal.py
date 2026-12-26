"""SoulSync's WSGI entrypoint (its wsgi.py), with Tidal downloads always passing AcoustID.

AcoustID names some recordings unlike Tidal ('Suite Sevilla: Cuaderno 1 "El Real": Feria' for
'Feria'), so right files were quarantined and replaced by worse Soulseek ones.
"""

import functools
import logging

logger = logging.getLogger("soulsync.trust_tidal")


def trust_tidal():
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
    install()
except Exception:
    logger.exception("Tidal downloads are not trusted: SoulSync's startup changed")

from wsgi import application  # noqa: F401  # ty: ignore[import-not-found]
