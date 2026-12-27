{
  lib,
  rustPlatform,
  fetchFromGitHub,
  makeWrapper,
  pkg-config,
  bzip2,
  openssl,
  xz,
  zstd,
  ffmpeg-headless,
  vulkan-loader,
}:

# vertd: VERT's video conversion backend, which drives ffmpeg (VA-API, NVENC or software)
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "vertd";
  # Only `nightly-<commit>` tags: versions are commits on main
  version = "nightly-352463e1ae65a5afd87e250309656f4f2062d76a-unstable-2026-10-19";

  src = fetchFromGitHub {
    owner = "VERT-sh";
    repo = "vertd";
    rev = "9bf1ea2a2981396d90b11c295d42784c60d1f98f";
    hash = "sha256-ooUYHHx+YeMfXUAjZja6e02yMkqyVMtvsVgKmcnZtic=";
  };

  # GIFs always failed on VA-API, and long ones ran out of memory. Not fixed upstream as of this rev
  patches = [ ./gif.patch ];

  cargoHash = "sha256-PeGuJzd0Lxycp4x1kGdhhkpVXKfOrTn88bp5nVk6FXo=";

  nativeBuildInputs = [
    makeWrapper
    pkg-config
  ];

  # The zip crate's codecs, not its vendored copies; OpenSSL for the failure webhook's TLS
  buildInputs = [
    bzip2
    openssl
    xz
    zstd
  ];

  # Runs `ffmpeg`/`ffprobe` from PATH; wgpu dlopens the Vulkan loader to detect the GPU
  postInstall = ''
    wrapProgram $out/bin/vertd \
      --prefix PATH : ${lib.makeBinPath [ ffmpeg-headless ]} \
      --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
  '';

  meta = {
    description = "Video conversion backend of VERT, the self-hosted file converter";
    homepage = "https://github.com/VERT-sh/vertd";
    license = lib.licenses.gpl3Only;
    mainProgram = "vertd";
    platforms = lib.platforms.linux;
  };
})
