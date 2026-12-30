{
  lib,
  rustPlatform,
  fetchFromGitHub,
  fetchurl,
}:

let
  # Not in HushMic's source; its setup-assets.sh pins their checksums
  weights =
    model: hash:
    fetchurl {
      name = "${model}.weights.f32";
      url = "https://raw.githubusercontent.com/ceva-ip/DPDFNet/6a5dbd3ea5dbea88c30a2be8e7c689b5eb26b533/native_inference/artifacts/v1/${model}/weights.f32";
      inherit hash;
    };

  models = {
    dpdfnet8_48khz_hr = weights "dpdfnet8_48khz_hr" "sha256-Wlu2eoYZCQxU3CeTU2/oE/44EjsjbURfNDOq/jB1Up0=";
    # Fallback while the CPU is too busy for the main one
    dpdfnet2_48khz_hr = weights "dpdfnet2_48khz_hr" "sha256-y3JIuPzL/3sy8lTsLtAGHmBFFLLM2Y2ZfNCBqHZCTns=";
  };
in
# HushMic's noise suppression plugin alone, on its native engine (x86-64 with AVX2), without
# the app or ONNX Runtime
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "dpdfnet-ladspa";
  version = "1.1.1";

  src = fetchFromGitHub {
    owner = "Fovty";
    repo = "HushMic";
    tag = "v${finalAttrs.version}";
    hash = "sha256-WyFqbM2iYL01e4TIMhCvO9U9jt2BbYBnOuxkfTvBRcg=";
  };

  cargoHash = "sha256-uI9oaKpouSXP5fq6OVg2V6x4x+k1BF+jt1vfSSfQyRI=";

  buildAndTestSubdir = "crates/dpdfnet-ladspa";

  # The engine looks for `.weights.f32` files next to this one, which needn't exist
  env.HUSHMIC_BUILD_MODEL = "${placeholder "out"}/share/dpdfnet/dpdfnet8_48khz_hr.onnx";
  env.HUSHMIC_BUILD_DYLIB = "/onnxruntime-not-packaged";

  # The integration tests need the ONNX models
  cargoTestFlags = [ "--lib" ];

  # The engine rejects weights other than its own, so an update that changes them must fail here
  postInstall = ''
    mkdir $out/lib/ladspa
    mv $out/lib/libdpdfnet_ladspa.so $out/lib/ladspa/
  ''
  + lib.concatMapAttrsStringSep "\n" (model: file: ''
    grep -qF "$(sha256sum ${file} | cut -d' ' -f1)" \
      crates/hushmic-denoiser/native/models/${model}/manifest.json
    install -Dm644 ${file} $out/share/dpdfnet/${model}.weights.f32
  '') models;

  meta = {
    description = "DPDFNet noise suppression as a LADSPA plugin";
    homepage = "https://github.com/Fovty/HushMic";
    license = with lib.licenses; [
      mit
      asl20
    ];
    platforms = [ "x86_64-linux" ];
  };
})
